import os
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
NORMAL = "test/domain/people_tags_exception_codes_test.dart"
NORMAL_2 = "test/domain/util/attachment_filename_test.dart"
MR = "test/trust_untrust_graph_readers_pg_test.dart"
ISOLATED = "test/data/database/main_db_scope_admission_pg_test.dart"
EXCLUSIONS = ["-x", "perf", "-x", "load"]


def dry_run(*files):
    out = subprocess.run(
        ["bash", str(ROOT / "scripts/run_tests.sh"), "--dry-run", "-j", "2", "server-files", *files],
        capture_output=True, text=True, check=True, cwd=ROOT,
        env={**os.environ, "TENTURA_TEST_CHUNK": "2"},
    ).stderr
    prefix = "[run-tests] dart test "
    return [
        line.removeprefix(prefix).split(" (timeout ", 1)[0].split()
        for line in out.splitlines()
        if line.startswith(prefix)
    ]


class ServerFilesDryRunTest(unittest.TestCase):
    def test_groups_run_separately(self):
        self.assertEqual(
            dry_run(NORMAL, MR, ISOLATED, NORMAL_2),
            [
                ["-j", "2", *EXCLUSIONS, NORMAL, NORMAL_2],
                ["-j", "1", *EXCLUSIONS, MR],
                ["-j", "1", *EXCLUSIONS, ISOLATED],
            ],
        )

    def test_each_isolated_file_alone(self):
        self.assertEqual(
            dry_run(ISOLATED, NORMAL),
            [
                ["-j", "2", *EXCLUSIONS, NORMAL],
                ["-j", "1", *EXCLUSIONS, ISOLATED],
            ],
        )


if __name__ == "__main__":
    unittest.main()
