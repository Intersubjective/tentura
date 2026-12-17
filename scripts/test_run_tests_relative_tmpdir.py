"""Filtered test runs distinguish passes from no matches with relative TMPDIR."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
TEST_FILE = "test/selection_test.dart"


class FilteredRunWithRelativeTmpdirTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(dir=ROOT)
        self.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        scripts = self.repo / "scripts"
        scripts.mkdir()
        for name in ("run_tests.sh", "test_tags.py"):
            shutil.copy2(ROOT / "scripts" / name, scripts / name)

        # Keep the real profile dispatch and file selection, without queuing
        # for the cleanup wrapper or launching either SDK in this self-test.
        self.write_executable(scripts / "run_with_test_cleanup.sh", """#!/bin/bash
while [[ "$1" != -- ]]; do shift; done
shift
exec "$@"
""")
        for package, runner in (("server", "dart"), ("client", "flutter")):
            source = self.repo / "packages" / package / TEST_FILE
            source.parent.mkdir(parents=True)
            source.write_text("""import 'package:test/test.dart';

void main() {
  test('selected test passes', () {}, tags: 'smoke');
  test('another test passes', () {});
}
""")
            self.write_executable(scripts / runner, """#!/usr/bin/env python3
import json, os, sys
args = sys.argv[1:]
assert args[0] == "test" and os.path.isfile("test/selection_test.dart"), args
names = [arg.split("=", 1)[1] for arg in args if arg.startswith("--plain-name=")]
required_tag = args[args.index("--tags") + 1] if "--tags" in args else None
ran = [name for name, tags in (("selected test passes", {"smoke"}),
                              ("another test passes", set()))
       if all(wanted in name for wanted in names)
       and (required_tag is None or required_tag in tags)]
print(json.dumps([os.getcwd(), args, ran]))
sys.exit(0 if ran else 79)
""")

    def write_executable(self, path, source):
        path.write_text(source)
        path.chmod(0o755)

    def run_selection(self, package, selectors, expected_batches):
        result = subprocess.run(
            ["bash", "scripts/run_tests.sh", "-j", "1", f"{package}-files",
             TEST_FILE, *selectors],
            cwd=self.repo,
            env={**os.environ, "TMPDIR": ".", "TENTURA_TEST_CHUNK": "1",
                 "PATH": f"{self.repo / 'scripts'}:{os.environ['PATH']}"},
            text=True, capture_output=True, timeout=15,
        )
        calls = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(len(calls), len(expected_batches), result.stderr)
        for (cwd, args, ran), (selector, expected_tests) in zip(calls, expected_batches):
            self.assertEqual(cwd, str(self.repo / "packages" / package))
            self.assertEqual(args[0], "test")
            self.assertIn(TEST_FILE, args)
            for arg in selector:
                self.assertIn(arg, args)
            self.assertEqual(ran, expected_tests, result.stderr)
        return result

    def assert_matching_and_empty_selections(self, package, matching, empty):
        # An empty runner batch exits 79. It must still be rejected by the
        # profile, not silently succeed if selection validation gets bypassed.
        unmatched = self.run_selection(package, empty, [(empty, [])])
        self.assertEqual(unmatched.returncode, 1, unmatched.stderr)
        self.assertIn("the selection ran no test:", unmatched.stderr)

        matched = self.run_selection(
            package, matching, [(matching, ["selected test passes"])]
        )
        self.assertEqual(matched.returncode, 0, matched.stderr)
        self.assertNotIn("ran no test:", matched.stderr)

    def test_named_selection_succeeds_only_when_a_test_matches(self):
        for package in ("server", "client"):
            with self.subTest(package=package):
                self.assert_matching_and_empty_selections(
                    package, ("--plain-name=selected test passes",),
                    ("--plain-name=missing test",),
                )

    def test_tagged_selection_succeeds_only_when_a_test_matches(self):
        for package in ("server", "client"):
            with self.subTest(package=package):
                self.assert_matching_and_empty_selections(
                    package, ("--tags", "smoke"), ("--tags", "missing"),
                )

    def test_repeated_server_names_succeed_when_each_matches(self):
        first = "--plain-name=selected test passes"
        second = "--plain-name=another test passes"
        result = self.run_selection(
            "server", (first, second),
            [((first,), ["selected test passes"]), ((second,), ["another test passes"])],
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("ran no test:", result.stderr)

    def test_repeated_server_names_report_only_the_unmatched_name(self):
        first = "--plain-name=selected test passes"
        missing = "--plain-name=missing test"
        result = self.run_selection(
            "server", (first, missing), [((first,), ["selected test passes"]), ((missing,), [])]
        )
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn(f"the selection {missing} ran no test:", result.stderr)
        self.assertNotIn(f"the selection {first} ran no test:", result.stderr)


if __name__ == "__main__":
    unittest.main()
