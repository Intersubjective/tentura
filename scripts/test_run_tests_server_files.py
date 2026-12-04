import json
import os
import shutil
import subprocess
import tempfile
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


class ServerFilesNameFilterTest(unittest.TestCase):
    def test_multiword_name_filter_reaches_dart_without_file_scan_errors(self):
        test_name = "an invite claim keeps its row locked and uncommitted until release"
        name_filter = f"--plain-name={test_name}"
        with tempfile.TemporaryDirectory() as temporary:
            repo = Path(temporary)
            scripts = repo / "scripts"
            scripts.mkdir()
            shutil.copy2(ROOT / "scripts/run_tests.sh", scripts / "run_tests.sh")

            # Keep the real runner and file scans. Replace the cleanup
            # launcher and Dart to observe the invocation without a test queue.
            wrapper = scripts / "run_with_test_cleanup.sh"
            wrapper.write_text(
                '#!/bin/bash\nwhile [[ "$1" != -- ]]; do shift; done\nshift\nexec "$@"\n'
            )
            wrapper.chmod(0o755)
            dart = repo / "bin/dart"
            dart.parent.mkdir()
            dart.write_text(
                "#!/usr/bin/env python3\n"
                "import json, sys\n"
                "print(json.dumps(sys.argv[1:]))\n"
            )
            dart.chmod(0o755)
            test_file = repo / "packages/server" / NORMAL
            test_file.parent.mkdir(parents=True)
            test_file.write_text("library;\n")

            result = subprocess.run(
                [
                    "bash", str(scripts / "run_tests.sh"), "-j", "2",
                    "server-files", NORMAL, name_filter,
                ],
                cwd=repo,
                env={
                    **os.environ,
                    "PATH": f"{dart.parent}:{os.environ['PATH']}",
                    "TENTURA_TEST_CHUNK": "2",
                    "LC_ALL": "C",
                },
                text=True,
                capture_output=True,
                timeout=15,
            )

        self.assertEqual(result.returncode, 0, result.stderr)
        calls = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(len(calls), 1, calls)
        call = calls[0]
        self.assertEqual(call[0], "test")
        self.assertEqual(call.count(NORMAL), 1)
        self.assertEqual(call.count(name_filter), 1)
        self.assertNotRegex(result.stderr, r"(?m)^awk:.*(?:cannot open|No such file)")


if __name__ == "__main__":
    unittest.main()
