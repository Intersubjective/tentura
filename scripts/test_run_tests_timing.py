#!/usr/bin/env python3
"""Timing-sensitive tests (tag `timing`) stay out of every bead profile and run
only in timing-sweep (docs/testing-resource-profile.md, "Timing-sensitive
tests"). Dry runs against a fixture checkout; nothing is executed."""

import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent.parent

UNIT = "test/unit_test.dart"
MIXED = "test/mixed_timing_test.dart"
WHOLE = "test/whole_timing_test.dart"
PG = "test/plain_pg_test.dart"
PG_WHOLE = "test/pg_whole_timing_test.dart"
MENTION = "test/mentions_timing_test.dart"

PLAIN = "import 'package:test/test.dart';\n\nvoid main() {\n  test('a', () {});\n}\n"
SERVER = {
    UNIT: PLAIN,
    MIXED: (
        "import 'package:test/test.dart';\n\nvoid main() {\n"
        "  test('fast', () {});\n"
        "  test('slow', () {}, tags: ['timing']);\n}\n"
    ),
    WHOLE: "@Tags(['timing'])\nlibrary;\n\n" + PLAIN,
    PG: "@Tags(['pg'])\nlibrary;\n\n" + PLAIN,
    PG_WHOLE: "@Tags(['pg', 'multi-connection', 'timing'])\nlibrary;\n\n" + PLAIN,
    # Quotes the word without declaring the tag: never a timing suite.
    MENTION: "import 'package:test/test.dart';\n\nvoid main() {\n"
             "  test('a', () => expect('timing', isNotEmpty));\n}\n",
}
CLIENT = {
    "test/a_test.dart": PLAIN,
    "test/mixed_timing_test.dart": SERVER[MIXED],
    "test/whole_timing_test.dart": SERVER[WHOLE],
}


class TimingFixture:
    def __init__(self, case, changed=()):
        temporary = tempfile.TemporaryDirectory(prefix="tentura-timing-")
        case.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        (self.repo / "scripts").mkdir()
        for name in ("run_tests.sh", "affected_tests.py", "ci_select_tests.py"):
            shutil.copy2(ROOT / "scripts" / name, self.repo / "scripts" / name)
        for package, files in (("server", SERVER), ("client", CLIENT)):
            for path, source in files.items():
                self.write(f"packages/{package}/{path}", source)
        # Only `git diff` answers: the changed files the affected profiles see.
        self.write("bin/git", "#!/bin/sh\n"
                   f"if [ \"$1\" = diff ]; then printf '%s\\n' {shlex.join(changed)}; fi\n")
        (self.repo / "bin/git").chmod(0o755)

    def write(self, path, text):
        target = self.repo / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text)

    def dry_run(self, *arguments, check=True):
        return subprocess.run(
            ["bash", "scripts/run_tests.sh", "--dry-run", *arguments],
            cwd=self.repo, text=True, capture_output=True, timeout=30, check=check,
            env={**os.environ, "PATH": f"{self.repo / 'bin'}:{os.environ['PATH']}",
                 "LC_ALL": "C"},
        )


def commands(stderr, tool):
    """Each logged `<tool> test ...` command as its argument list."""
    prefix = f"[run-tests] {tool} test "
    return [
        shlex.split(line.removeprefix(prefix).split(" (timeout ", 1)[0])
        for line in stderr.splitlines() if line.startswith(prefix)
    ]


def files(command):
    return sorted(arg for arg in command if arg.endswith("_test.dart"))


def excludes_timing(command):
    return any(flag in ("-x", "--exclude-tags") and value == "timing"
               for flag, value in zip(command, command[1:]))


class BeadProfilesExcludeTimingTest(unittest.TestCase):
    def assert_every_command_excludes_timing(self, result, tool="dart"):
        runs = commands(result.stderr, tool)
        self.assertTrue(runs, result.stderr)
        for run in runs:
            self.assertTrue(excludes_timing(run), run)
            self.assertNotIn(WHOLE, run)
            self.assertNotIn(PG_WHOLE, run)
        return runs

    def test_server_unit_drops_wholly_tagged_files_and_excludes_the_tag(self):
        result = TimingFixture(self).dry_run("-j", "2", "server-unit")
        runs = self.assert_every_command_excludes_timing(result)
        self.assertEqual(files(sum(runs, [])), sorted([UNIT, MIXED, MENTION]))
        self.assertIn(f"skipping timing-sensitive suite (timing-sweep / pre-push / CI): "
                      f"packages/server/{WHOLE}", result.stderr)

    def test_server_pg_keeps_the_existing_exclusions_and_adds_timing(self):
        result = TimingFixture(self).dry_run("-j", "2", "server-pg")
        [run] = self.assert_every_command_excludes_timing(result)
        self.assertEqual(run[run.index("--tags") + 1], "pg")
        for tag in ("mr", "perf", "load", "timing"):
            self.assertIn(["-x", tag], [run[i:i + 2] for i in range(len(run) - 1)])
        self.assertEqual(files(run), [PG])

    def test_server_affected_never_passes_a_wholly_tagged_file(self):
        changed = [f"packages/server/{path}" for path in (UNIT, WHOLE, PG_WHOLE)]
        result = TimingFixture(self, changed).dry_run("-j", "2", "server-affected")
        runs = self.assert_every_command_excludes_timing(result)
        self.assertEqual(files(sum(runs, [])), [UNIT])

    def test_a_selection_of_only_timing_files_runs_nothing_instead_of_failing(self):
        # dart test exits 79 ("No tests ran") when every test is excluded.
        fixture = TimingFixture(self, [f"packages/server/{WHOLE}"])
        for arguments in (("server-files", WHOLE), ("server-affected",)):
            with self.subTest(profile=arguments[0]):
                result = fixture.dry_run("-j", "2", *arguments)
                self.assertEqual(commands(result.stderr, "dart"), [], result.stderr)
                self.assertIn("skipping timing-sensitive suite", result.stderr)

    def test_server_files_runs_timing_tests_only_when_asked(self):
        fixture = TimingFixture(self)
        for option in (["--tags", "timing"], ["-t", "timing"], ["--tags=timing"]):
            with self.subTest(option=option):
                result = fixture.dry_run("-j", "2", "server-files", *option, WHOLE, MIXED)
                [run] = commands(result.stderr, "dart")
                self.assertFalse(excludes_timing(run), run)
                self.assertEqual(files(run), sorted([WHOLE, MIXED]))

    def test_client_profiles_exclude_the_tag_and_drop_wholly_tagged_files(self):
        fixture = TimingFixture(self, ["packages/client/test/whole_timing_test.dart",
                                       "packages/client/test/a_test.dart"])
        for arguments in (("client-all",), ("client-affected",),
                          ("client-files", "test/a_test.dart", "test/whole_timing_test.dart")):
            with self.subTest(profile=arguments[0]):
                result = fixture.dry_run("-j", "2", *arguments)
                runs = self.assert_every_command_excludes_timing(result, "flutter")
                self.assertNotIn("test/whole_timing_test.dart", files(sum(runs, [])))
                self.assertIn("test/a_test.dart", files(sum(runs, [])))


class TimingSweepTest(unittest.TestCase):
    def test_sweep_runs_only_tagged_files_serially_server_then_client(self):
        result = TimingFixture(self).dry_run("timing-sweep")
        [server] = commands(result.stderr, "dart")
        [client] = commands(result.stderr, "flutter")
        for run in (server, client):
            self.assertEqual(run[run.index("-j") + 1], "1", run)
            self.assertEqual(run[run.index("--tags") + 1], "timing", run)
            self.assertFalse(excludes_timing(run), run)
        self.assertIn(["-x", "perf"], [server[i:i + 2] for i in range(len(server) - 1)])
        self.assertEqual(files(server), sorted([MIXED, WHOLE, PG_WHOLE]))
        self.assertEqual(files(client), ["test/mixed_timing_test.dart",
                                         "test/whole_timing_test.dart"])
        lines = result.stderr.splitlines()
        first = lambda tool: next(i for i, line in enumerate(lines)
                                  if line.startswith(f"[run-tests] {tool} test "))
        self.assertLess(first("dart"), first("flutter"))
        # Exclusive lane and one job, whatever -j the caller passes.
        self.assertRegex(result.stderr, r"(?m)^\[run-tests\] timing-sweep exclusive "
                                        r"MemAvailable=\d+ MiB -j 1$")
        forced = TimingFixture(self).dry_run("-j", "4", "timing-sweep")
        for tool in ("dart", "flutter"):
            [run] = commands(forced.stderr, tool)
            self.assertEqual(run[run.index("-j") + 1], "1", run)

    def test_sweep_is_documented_and_wired_into_pre_push_and_ci_audit(self):
        script = (ROOT / "scripts/run_tests.sh").read_text()
        self.assertIn("timing-sweep) timing_sweep ;;", script)
        self.assertRegex((ROOT / "scripts/prepush_ci_check.sh").read_text(),
                         r"(?m)^check timing-sweep scripts/run_tests\.sh timing-sweep$")
        audit = (ROOT / ".github/workflows/ci-audit.yml").read_text()
        self.assertIn("  timing-sweep:\n", audit)
        self.assertIn("dart test -j 1 --tags timing --exclude-tags perf,load", audit)
        self.assertIn("flutter test --no-pub -j 1", audit)
        doc = (ROOT / "docs/testing-resource-profile.md").read_text()
        self.assertIn("## Timing-sensitive tests", doc)
        self.assertIn("| `timing-sweep` |", doc)
        for package in ("server", "client"):
            self.assertRegex((ROOT / f"packages/{package}/dart_test.yaml").read_text(),
                             r"(?m)^  timing:")


if __name__ == "__main__":
    unittest.main()
