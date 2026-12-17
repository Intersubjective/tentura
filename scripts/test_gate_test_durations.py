"""scripts/gate_test_durations.py: longest-first order of server gate files."""

import json
import os
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))

import gate_test_durations as G  # noqa: E402

SCRIPT = ROOT / "scripts/gate_test_durations.py"


class OrderTest(unittest.TestCase):
    def test_longest_first_unknown_weighs_the_mean_ties_keep_order(self):
        table = {"test/long_test.dart": 90.0, "test/short_test.dart": 1.0, "test/zero_test.dart": 0.0,
                 "test/mid_test.dart": 29.0}
        files = ["test/short_test.dart", "test/new_test.dart", "test/zero_test.dart", "test/long_test.dart",
                 "test/other_new_test.dart", "test/mid_test.dart"]
        # mean = 30: the two unknown files sit between 90 and 29, in their given order.
        self.assertEqual(G.order(files, table), [
            "test/long_test.dart", "test/new_test.dart", "test/other_new_test.dart",
            "test/mid_test.dart", "test/short_test.dart", "test/zero_test.dart",
        ])

    def test_result_is_a_permutation_with_duplicates(self):
        files = ["test/a_test.dart", "test/b_test.dart", "test/a_test.dart"]
        result = G.order(files, {"test/b_test.dart": 5.0, "test/old_test.dart": 1.0})
        self.assertEqual(sorted(result), sorted(files))
        self.assertEqual(result[0], "test/b_test.dart")

    def test_empty_or_unusable_table_keeps_the_given_order(self):
        files = ["test/z_test.dart", "test/a_test.dart", "test/m_test.dart"]
        self.assertEqual(G.order(files, {}), files)
        self.assertEqual(G.order(files, {"test/a_test.dart": "slow"}), files)

    def test_cli_reads_the_table_and_survives_a_missing_one(self):
        with tempfile.TemporaryDirectory() as tmp:
            table = Path(tmp) / "t.json"
            table.write_text(json.dumps({"server": {"test/b_test.dart": 9.0, "test/old_test.dart": 1.0}}))
            files = ["test/a_test.dart", "test/b_test.dart"]
            out = subprocess.run([sys.executable, str(SCRIPT), "order", "--table", str(table), "--", *files],
                                 capture_output=True, text=True, check=True).stdout.split()
            self.assertEqual(out, ["test/b_test.dart", "test/a_test.dart"])
            out = subprocess.run([sys.executable, str(SCRIPT), "order", "--table", str(Path(tmp) / "gone.json"),
                                  "--", *files], capture_output=True, text=True, check=True).stdout.split()
            self.assertEqual(out, files)

    def test_committed_table_is_usable(self):
        table = G.load(G.TABLE)
        self.assertGreater(len(table), 100)
        self.assertTrue(all(isinstance(v, (int, float)) and v >= 0 for v in table.values()))


LOG = """$ ./scripts/run_tests.sh server-affected-db
purpose=x
[run-tests] dart test -j 6 -x perf test/a_pg_test.dart test/b_pg_test.dart
00:00 +0: loading test/a_pg_test.dart
00:01 +0: loading test/b_pg_test.dart
00:03 +1: test/b_pg_test.dart: one
\x1b[32m00:40 +2: test/a_pg_test.dart: slow one
00:41 +3: All tests passed!
[run-tests] dart test -j 6 -x perf test/a_pg_test.dart
00:00 +0: loading test/a_pg_test.dart
00:20 +1 ~1 -1: test/a_pg_test.dart: again [E]
"""


class UpdateTest(unittest.TestCase):
    def test_spans_per_invocation(self):
        self.assertEqual(G.spans(LOG.splitlines()), {"test/a_pg_test.dart": [40.0, 20.0], "test/b_pg_test.dart": [2.0]})

    def test_update_reads_server_gate_logs_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            logs = Path(tmp) / "logs"
            (logs / "run1").mkdir(parents=True)
            (logs / "run1/check-1-regression-1.log").write_text(LOG)
            (logs / "run1/check-2-regression-2.log").write_text(
                "$ ./scripts/run_tests.sh server-mr client-affected\n00:00 +0: loading test/c_test.dart\n"
                "09:00 +1: test/c_test.dart: x\n")
            out = Path(tmp) / "t.json"
            self.assertEqual(G.update(logs, 14, out), 0)
            data = json.loads(out.read_text())
            self.assertEqual(data["server"], {"test/a_pg_test.dart": 30.0, "test/b_pg_test.dart": 2.0})
            self.assertEqual(data["_logs"], 1)


class RunTestsOrderTest(unittest.TestCase):
    """server-affected hands run_chunked the selection longest first, and keeps
    the selection's order when the helper's answer is not the same files."""

    FILES = ("test/a_test.dart", "test/b_test.dart", "test/c_test.dart")

    def dry_run(self, table=None, helper=None, failing_sort=False):
        with tempfile.TemporaryDirectory(prefix="tentura-gate-order-") as directory:
            repo = Path(directory)
            (repo / "scripts").mkdir()
            for name in ("run_tests.sh", "test_tags.py", "affected_tests.py", "ci_select_tests.py",
                         "gate_test_durations.py"):
                shutil.copy2(ROOT / "scripts" / name, repo / "scripts" / name)
            if helper is not None:
                (repo / "scripts/gate_test_durations.py").write_text(helper)
            (repo / "scripts/gate_test_durations.json").write_text(json.dumps({"server": table or {}}))
            changed = []
            for path in self.FILES:
                target = repo / "packages/server" / path
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text("import 'package:test/test.dart';\n\nvoid main() => test('x', () {});\n")
                changed.append(f"packages/server/{path}")
            git = repo / "bin/git"
            git.parent.mkdir()
            git.write_text("#!/bin/sh\n"
                           f"if [ \"$1\" = diff ]; then printf '%s\\n' {shlex.join(changed)}; fi\n")
            git.chmod(0o755)
            if failing_sort:
                # Fails every sort; the guard must then keep the given order
                # instead of comparing two empty results as equal.
                (git.parent / "sort").write_text("#!/bin/sh\nexit 1\n")
                (git.parent / "sort").chmod(0o755)
            result = subprocess.run(
                ["bash", "scripts/run_tests.sh", "--dry-run", "-j", "2", "server-affected"],
                cwd=repo, text=True, capture_output=True, timeout=30, check=True,
                env={**os.environ, "PATH": f"{git.parent}:{os.environ['PATH']}", "TENTURA_TEST_CHUNK": "2"},
            )
        prefix = "[run-tests] dart test "
        chunks = [
            [a for a in shlex.split(line.removeprefix(prefix).split(" (timeout ", 1)[0]) if a.endswith("_test.dart")]
            for line in result.stderr.splitlines() if line.startswith(prefix)
        ]
        return chunks, result.stderr

    def test_longest_first_across_chunks(self):
        chunks, err = self.dry_run({"test/c_test.dart": 50.0, "test/a_test.dart": 10.0})
        # b is unknown: it weighs the mean (30).
        self.assertEqual(chunks, [["test/c_test.dart", "test/b_test.dart"], ["test/a_test.dart"]], err)

    def test_a_helper_that_drops_a_file_leaves_the_order_alone(self):
        helper = "import sys\nprint(sys.argv[-1])\n"
        chunks, err = self.dry_run({"test/c_test.dart": 50.0}, helper)
        self.assertEqual(sorted(sum(chunks, [])), list(self.FILES), err)
        self.assertEqual(sum(chunks, []), list(self.FILES), err)
        self.assertIn("kept the selection order", err)

    def test_a_failing_helper_leaves_the_order_alone(self):
        chunks, err = self.dry_run({"test/c_test.dart": 50.0}, "raise SystemExit(3)\n")
        self.assertEqual(sum(chunks, []), list(self.FILES), err)
        self.assertIn("kept the selection order", err)

    def test_a_failing_sort_with_a_truncated_helper_keeps_the_order(self):
        helper = "import sys\nprint(sys.argv[-1])\n"
        chunks, err = self.dry_run({"test/c_test.dart": 50.0}, helper, failing_sort=True)
        self.assertEqual(sum(chunks, []), list(self.FILES), err)
        self.assertIn("kept the selection order", err)

    def test_a_helper_with_successful_empty_output_keeps_the_order(self):
        chunks, err = self.dry_run({"test/c_test.dart": 50.0}, "")
        self.assertEqual(sum(chunks, []), list(self.FILES), err)
        self.assertIn("kept the selection order", err)

    def test_an_equal_length_substitution_keeps_the_order(self):
        helper = "import sys\nfiles = sys.argv[sys.argv.index('--') + 1:]\nprint('\\n'.join([files[0]] * len(files)))\n"
        chunks, err = self.dry_run({"test/c_test.dart": 50.0}, helper)
        self.assertEqual(sum(chunks, []), list(self.FILES), err)
        self.assertIn("kept the selection order", err)


if __name__ == "__main__":
    unittest.main()
