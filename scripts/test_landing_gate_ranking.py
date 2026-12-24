"""scripts/landing_gate_ranking.py on synthetic Alloy history.

Run with python3 scripts/test_landing_gate_ranking.py.
"""

import json
import os
from pathlib import Path
import sqlite3
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import landing_gate_ranking as ranking  # noqa: E402

SG = "./scripts/run_tests.sh server-gates"
SU = "./scripts/run_tests.sh server-unit"
SA = "./scripts/run_tests.sh server-affected"
CG = "./scripts/run_tests.sh client-gates"
CA = "./scripts/run_tests.sh client-affected"
SF = "./scripts/run_tests.sh server-fast"
SDB = "./scripts/run_tests.sh server-affected-db"
PURPOSE = {SG: "server gates", SU: "server unit", SA: "server affected", CG: "client gates", CA: "client affected",
           SF: "server fast", SDB: "server affected db"}
RECIPE = f"""name: x
landing_gate:
- paths:
  - packages/server/**
  checks:
  - cmd: {SG}
    purpose: {PURPOSE[SG]}
    timeout_minutes: 15
  - cmd: {SU}
    purpose: {PURPOSE[SU]}
  - cmd: {SA}
    purpose: {PURPOSE[SA]}
    rerun_on_base: ./scripts/run_tests.sh server-files {{files}}
  - cmd: {SF}
    purpose: {PURPOSE[SF]}
  - cmd: {SDB}
    purpose: {PURPOSE[SDB]}
- paths:
  - packages/client/**
  checks:
  - cmd: {CG}
    purpose: {PURPOSE[CG]}
  - cmd: {CA}
    purpose: {PURPOSE[CA]}
memory:
  max_chars: 1
"""


class History:
    """A fake .alloy: runs table, check logs with start-ms names and mtimes."""

    def __init__(self, root: Path):
        self.root = root
        self.logs = root / "logs"
        self.recipes = root / "recipes"
        self.recipes.mkdir(parents=True)
        (self.recipes / "tdd.yaml").write_text(RECIPE)
        (self.recipes / "fast.yaml").write_text(RECIPE)  # duplicates collapse
        self.db = root / "alloy.db"
        connection = sqlite3.connect(self.db)
        connection.execute(
            "CREATE TABLE runs (run_id TEXT, base_commit TEXT, committed_sha TEXT, started_at TEXT)")
        connection.commit()
        connection.close()
        self.clock = 1_800_000_000.0
        self.count = 0

    def run(self, run_id, rounds, started="2099-01-01T00:00:00"):
        """rounds: [[(cmd, exit, seconds), ...], ...]; an agent call separates rounds."""
        connection = sqlite3.connect(self.db)
        connection.execute("INSERT INTO runs VALUES (?, NULL, NULL, ?)", (run_id, started))
        connection.commit()
        connection.close()
        directory = self.logs / run_id
        directory.mkdir(parents=True)
        for checks in rounds:
            self.artefact(directory / f"{int(self.clock * 1000)}-codex-x.json", "{}", 30)
            for command, exit_code, seconds in checks:
                start = self.clock
                self.count += 1
                path = directory / f"check-{self.count}-regression-{int(start * 1000)}.log"
                self.artefact(path, f"$ {command}\npurpose={PURPOSE[command]}\nkind=regression\nexit={exit_code}\n\n",
                              seconds)

    def artefact(self, path, text, seconds):
        self.clock += seconds
        path.write_text(text)
        os.utime(path, (self.clock, self.clock))

    def collect(self):
        return ranking.collect(self.db, self.logs, self.recipes, self.root, 10_000,
                               ranking.datetime(2099, 1, 2, tzinfo=ranking.timezone.utc))


class RankingTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="gate-ranking-")
        self.addCleanup(temporary.cleanup)
        self.history = History(Path(temporary.name))

    def test_recipe_gate_reads_entries_once(self):
        entries = ranking.recipe_gate(self.history.recipes)
        self.assertEqual(len(entries), 2)
        self.assertEqual(entries[0]["paths"], ["packages/server/**"])
        self.assertEqual(entries[0]["checks"][2], (SA, PURPOSE[SA]))

    def test_stop_rate_cost_and_rounds_from_logs(self):
        h = self.history
        # Round 1 stops on red server-affected; round 2 (after implement) is green.
        h.run("r1", [[(SG, 0, 40), (SU, 0, 500), (SA, 1, 600)], [(SG, 0, 40), (SU, 0, 500), (SA, 0, 600)]])
        # A red the gate excused (not the last of its round) does not count as a stop.
        h.run("r2", [[(SG, 0, 40), (SU, 1, 480), (SA, 0, 620)]])
        samples, _ = h.collect()
        stops = {(s["run"], s["command"], s["round"]): s["stopped"] for s in samples}
        self.assertTrue(stops[("r1", SA, 1)])
        self.assertFalse(stops[("r1", SA, 2)])
        self.assertFalse(stops[("r2", SU, 1)])
        self.assertTrue(all(s["exact"] for s in samples))
        result = ranking.rank(samples, ranking.datetime(2099, 1, 2, tzinfo=ranking.timezone.utc))
        sa = result["commands"][SA]["by_area"]["*"]
        self.assertEqual((sa["n"], sa["fails"]), (3, 1))
        self.assertAlmostEqual(sa["cost_s"], 600, delta=1)
        self.assertEqual(sa["cost_source"], "exact")
        self.assertEqual(result["commands"][SA]["by_area"]["server"]["n"], 3, "bucket from the entries that ran")

    def test_smoothing_keeps_a_rare_command_near_the_global_rate(self):
        h = self.history
        for index in range(20):
            h.run(f"s{index}", [[(SG, 0, 40), (SU, 0, 500), (SA, 1 if index < 4 else 0, 600)]])
        h.run("one", [[(CG, 1, 80)]])  # a single red client-gates run
        samples, _ = h.collect()
        result = ranking.rank(samples, ranking.datetime(2099, 1, 2, tzinfo=ranking.timezone.utc))
        cg = result["commands"][CG]["by_area"]["*"]
        p0 = result["prior"]["global_stop_rate"]
        self.assertLess(cg["p_fail"], 0.4, "one red run is not p_fail 1.0")
        self.assertAlmostEqual(cg["p_fail"], (1 + 5 * p0) / (1 + 5), places=3)

    def test_conditional_buckets_and_constraints(self):
        h = self.history
        for index in range(6):
            h.run(f"both{index}", [[(SG, 0, 40), (SU, 0, 500), (SA, 0, 600), (CG, 0, 80), (CA, 1, 300)]])
            h.run(f"client{index}", [[(CG, 0, 80), (CA, 0, 300)]])
        samples, entries = h.collect()
        result = ranking.rank(samples, ranking.datetime(2099, 1, 2, tzinfo=ranking.timezone.utc))
        ca = result["commands"][CA]["by_area"]
        self.assertGreater(ca["client+server"]["p_fail"], ca["client"]["p_fail"])
        self.assertIn({"before": CG, "after": CA, "why": ranking.CONSTRAINTS[0][2]}, result["constraints"])
        both = ranking.order([SG, SU, SA, CG, CA], result, "client+server")
        self.assertLess(both.index(CG), both.index(CA))
        self.assertEqual(both[:2], [CG, CA], "the likely-red client suite and its codegen gate go first")
        replay = ranking.simulate(samples, entries, result)
        self.assertEqual(replay["stopped_rounds"], 6)
        self.assertLess(replay["minutes_before_red_ranked_order"], replay["minutes_before_red_recipe_order"])

    def test_server_affected_split_keeps_gates_fast_db_order(self):
        sf, sdb = SF, SDB
        h = self.history
        # Statistics that alone would put the DB half first: it fails often
        # and server-gates / server-fast never do.
        for index in range(8):
            h.run(f"split{index}", [[(SG, 0, 600), (sf, 0, 900), (sdb, 1, 60)]])
        samples, _ = h.collect()
        result = ranking.rank(samples, ranking.datetime(2099, 1, 2, tzinfo=ranking.timezone.utc))
        for before, after in ((SG, sf), (SG, sdb), (sf, sdb)):
            self.assertIn((before, after), {(c["before"], c["after"]) for c in result["constraints"]})
        for area in ("*", "server"):
            self.assertEqual(ranking.order([sdb, sf, SG], result, area), [SG, sf, sdb])

    def test_estimated_cost_for_logs_named_by_their_end(self):
        h = self.history
        h.run("old", [[(SG, 0, 40)]])
        log = next((h.logs / "old").glob("check-*.log"))
        mtime = log.stat().st_mtime
        renamed = log.with_name(f"check-9-regression-{int(mtime * 1000)}.log")
        log.rename(renamed)
        os.utime(renamed, (mtime, mtime))
        samples, _ = h.collect()
        self.assertFalse(samples[0]["exact"])
        self.assertAlmostEqual(samples[0]["duration"], 40, delta=1, msg="gap to the previous artefact")

    def test_main_writes_a_ranking_alloy_can_read(self):
        h = self.history
        h.run("r1", [[(SG, 0, 40), (SU, 0, 500), (SA, 1, 600)]], started="2999-01-01T00:00:00")
        out = h.root / "ranking.json"
        code = ranking.main(["--db", str(h.db), "--logs", str(h.logs), "--recipes", str(h.recipes),
                             "--repo", str(h.root), "--out", str(out), "--top", "3"])
        self.assertEqual(code, 0)
        data = json.loads(out.read_text())
        self.assertEqual(data["version"], 1)
        self.assertIn("generated_at", data)
        for command in (SG, SU, SA):
            self.assertIn("*", data["commands"][command]["by_area"])

    def test_main_refuses_to_write_without_history(self):
        h = self.history
        out = h.root / "ranking.json"
        code = ranking.main(["--db", str(h.db), "--logs", str(h.logs), "--recipes", str(h.recipes),
                             "--repo", str(h.root), "--out", str(out)])
        self.assertEqual(code, 1)
        self.assertFalse(out.exists(), "no file: Alloy falls back to recipe order")


if __name__ == "__main__":
    unittest.main()
