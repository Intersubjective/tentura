#!/usr/bin/env python3
"""The concurrency caps in scripts/run_tests.sh match the 2026-12-13 measurement
(docs/testing-resource-profile.md, bead tentura-af85) and the 2026-12-15
multi-connection measurement."""
import os
import re
import shlex
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts" / "run_tests.sh"
DOC = ROOT / "docs" / "testing-resource-profile.md"

# profile -> (budget MiB, cap)
EXPECTED = {
    "server-unit": (1000, 8),
    "server-files": (1500, 8),
    "server-pg": (1500, 6),
    "server-mr": (0, 1),
    "multi-connection": (1500, 3),
    "client": (1500, 8),
}


def budget_table() -> dict[str, tuple[int, int]]:
    block = re.search(r"declare -A BUDGET=\((.*?)\n\)", SCRIPT.read_text(encoding="utf-8"), re.S)
    assert block, "BUDGET block not found in run_tests.sh"
    rows = re.findall(r'\[([\w-]+)\]="(\d+) (\d+)"', block.group(1))
    return {name: (int(budget), int(cap)) for name, budget, cap in rows}


class ConcurrencyCapsTest(unittest.TestCase):
    def test_caps_match_the_measured_table(self):
        self.assertEqual(budget_table(), EXPECTED)

    def test_measurement_doc_records_every_capped_profile(self):
        doc = DOC.read_text(encoding="utf-8")
        self.assertIn("Concurrency cap measurement (2026-12-13", doc)
        for profile in ("server-unit", "client-all", "server-pg", "server-files"):
            self.assertRegex(doc, rf"\| {profile}[^|]* \|")
        # The multi-connection group: its own measurement, decision and the
        # profile row that names its cap.
        self.assertIn("## Multi-connection group measurement (2026-12-15)", doc)
        self.assertRegex(doc, r"\| [^|]+ \| 3 \|[^\n]*\*\*raise to 3\*\*")
        self.assertIn("BUDGET[multi-connection]` = 1500 MiB, cap 3", doc)
        row = next(line for line in doc.splitlines() if line.startswith("| `server-affected` |"))
        self.assertIn("≤ 3 multi-connection", row)

    def test_server_files_profile_row_names_the_current_cap(self):
        doc = DOC.read_text(encoding="utf-8")
        row = next(line for line in doc.splitlines() if line.startswith("| `server-files <files>`"))
        self.assertTrue(row.rstrip().endswith("≤ 8 |"), row)


MULTI = "test/concurrent_query_test.dart"
UNIT = "test/format_test.dart"


class MultiConnectionBudgetDryRunTest(unittest.TestCase):
    """server-affected sizes the multi-connection group from MemAvailable:
    clamp(MemAvailable / 1500 MiB, 1, 3)."""

    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="tentura-multi-connection-")
        self.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        (self.repo / "scripts").mkdir()
        for name in ("test_tags.py", "affected_tests.py", "ci_select_tests.py"):
            shutil.copy2(ROOT / "scripts" / name, self.repo / "scripts" / name)
        # These tests cover the host budget in isolation; a real ancestor's
        # cgroup limit must not influence the generated commands.
        membership = self.repo / "cgroup-membership"
        membership.touch()
        (self.repo / "scripts/run_tests.sh").write_text(
            SCRIPT.read_text().replace("/proc/self/cgroup", str(membership)),
        )
        tests = {
            MULTI: "@Tags(['pg', 'multi-connection'])\nlibrary;\n\n"
                   "import 'package:test/test.dart';\n\nvoid main() {}\n",
            UNIT: "import 'package:test/test.dart';\n\nvoid main() {}\n",
        }
        for path, source in tests.items():
            target = self.repo / "packages/server" / path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(source)
        changed = shlex.join(f"packages/server/{path}" for path in tests)
        self.command("git", f"if [ \"$1\" = diff ]; then printf '%s\\n' {changed}; fi\n")
        # The runner reads MemAvailable with awk from /proc/meminfo.
        self.command("awk", 'if [[ "${!#}" == /proc/meminfo ]]; then\n'
                            '  set -- "${@:1:$#-1}" "$FIXTURE_MEMINFO"\nfi\n'
                            'exec /usr/bin/awk "$@"\n')

    def command(self, name, body):
        path = self.repo / "bin" / name
        path.parent.mkdir(exist_ok=True)
        path.write_text("#!/bin/bash\n" + body)
        path.chmod(0o755)

    def jobs(self, available_mib, **env):
        meminfo = self.repo / "meminfo"
        meminfo.write_text(f"MemTotal: 64000000 kB\nMemAvailable: {available_mib * 1024} kB\n")
        result = subprocess.run(
            ["bash", "scripts/run_tests.sh", "--dry-run", "server-affected"],
            cwd=self.repo, text=True, capture_output=True, timeout=30, check=True,
            env={**os.environ, "PATH": f"{self.repo / 'bin'}:{os.environ['PATH']}",
                 "FIXTURE_MEMINFO": str(meminfo), "TENTURA_TEST_MAX_JOBS": "", **env},
        )
        prefix = "[run-tests] dart test "
        for line in result.stderr.splitlines():
            if line.startswith(prefix) and MULTI in line:
                args = shlex.split(line.removeprefix(prefix).split(" (timeout ", 1)[0])
                self.assertNotIn(UNIT, args, "the multi-connection group runs on its own")
                self.assertIn(f"MemAvailable={available_mib} MiB", result.stderr)
                return int(args[args.index("-j") + 1])
        self.fail(f"no multi-connection batch:\n{result.stderr}")

    def test_job_count_follows_available_memory_up_to_the_cap(self):
        budget, cap = EXPECTED["multi-connection"]
        for available, jobs in ((budget - 1, 1), (budget, 1), (2 * budget, 2),
                                (3 * budget - 1, 2), (3 * budget, 3), (40_000, cap)):
            with self.subTest(mem_available_mib=available):
                self.assertEqual(self.jobs(available), jobs)

    def test_max_jobs_lowers_the_job_count_and_never_raises_it(self):
        for limit, available, jobs in (("2", 40_000, 2), ("8", 40_000, 3), ("2", 1500, 1), ("0", 40_000, 3)):
            with self.subTest(max_jobs=limit, mem_available_mib=available):
                self.assertEqual(self.jobs(available, TENTURA_TEST_MAX_JOBS=limit), jobs)


if __name__ == "__main__":
    unittest.main()
