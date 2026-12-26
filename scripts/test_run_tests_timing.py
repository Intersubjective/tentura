#!/usr/bin/env python3
"""Timing-sensitive tests (tag `timing`) never run in a bead profile and run
only in timing-sweep (docs/testing-resource-profile.md, "Timing-sensitive
tests").

The profiles really run here, against a fixture checkout whose `dart` and
`flutter` are a fake runner (FAKE_RUNNER): it knows every fixture test and its
tags (TRUTH, not read from the sources), applies the tag selectors the way the
real tools do (Flutter keeps only the last --exclude-tags), honours
@TestOn('browser') and exits 79 when nothing ran. The assertions are about the
tests that ran, not about the arguments that were passed."""

import json
import os
import re
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import test_tags  # noqa: E402

PLAIN = "import 'package:test/test.dart';\n\nvoid main() {\n  test('a', () {});\n}\n"
MIXED_SOURCE = ("import 'package:test/test.dart';\n\nvoid main() {\n"
                "  test('fast', () {});\n  test('slow', () {}, tags: ['timing']);\n}\n")

# path -> (source, library tags, {test: tags}, browser only)
SERVER = {
    "test/unit_test.dart": (PLAIN, [], {"a": []}, False),
    "test/mixed_timing_test.dart": (MIXED_SOURCE, [], {"fast": [], "slow": ["timing"]}, False),
    "test/whole_timing_test.dart": ("@Tags(['timing'])\nlibrary;\n\n" + PLAIN, ["timing"], {"a": []}, False),
    # Indented, typed list, after another annotation.
    "test/typed_timing_test.dart": (
        "  @TestOn('vm')\n  @Tags(<String>['timing'])\nlibrary;\n\n" + PLAIN, ["timing"], {"a": []}, False),
    "test/plain_pg_test.dart": ("@Tags(['pg'])\nlibrary;\n\n" + PLAIN, ["pg"], {"a": []}, False),
    # A comment that mentions the tag declares nothing.
    "test/commented_pg_test.dart": (
        "@Tags(['pg']) // not 'timing': no wall clock here\nlibrary;\n\n" + PLAIN, ["pg"], {"a": []}, False),
    "test/pg_whole_timing_test.dart": (
        "@Tags(['pg', 'multi-connection', 'timing'])\nlibrary;\n\n" + PLAIN,
        ["pg", "multi-connection", "timing"], {"a": []}, False),
    # Quotes the word without declaring the tag.
    "test/mentions_timing_test.dart": (
        "import 'package:test/test.dart';\n\nvoid main() {\n"
        "  test('a', () => expect('timing', isNotEmpty));\n}\n", [], {"a": []}, False),
    # The timing test lives in a `part` file.
    "test/part_host_test.dart": (
        "import 'package:test/test.dart';\n\npart 'part_host_tests.dart';\n\n"
        "void main() {\n  test('fast', () {});\n  partTests();\n}\n",
        [], {"fast": [], "slow": ["timing"]}, False),
    # MeritRank file whose only test is perf: an automatic batch of just this
    # file has no test left after the profile's own exclusions.
    "test/mr_perf_only_test.dart": (
        "@Tags(['pg', 'mr'])\nlibrary;\n\nimport 'package:test/test.dart';\n\n"
        "void main() {\n  test('bench', () {}, tags: ['perf']);\n}\n",
        ["pg", "mr"], {"bench": ["perf"]}, False),
    "test/mr_plain_test.dart": ("@Tags(['pg', 'mr'])\nlibrary;\n\n" + PLAIN, ["pg", "mr"], {"a": []}, False),
}
SERVER_PARTS = {
    "test/part_host_tests.dart": "part of 'part_host_test.dart';\n\n"
                                 "void partTests() {\n  test('slow', () {}, tags: ['timing']);\n}\n",
}
CLIENT = {
    "test/a_test.dart": (PLAIN, [], {"a": []}, False),
    "test/mixed_timing_test.dart": (MIXED_SOURCE, [], {"fast": [], "slow": ["timing"]}, False),
    "test/whole_timing_test.dart": ("@Tags(['timing'])\nlibrary;\n\n" + PLAIN, ["timing"], {"a": []}, False),
    "test/web_timing_test.dart": (
        "@Tags(['timing'])\n@TestOn('browser')\nlibrary;\n\n" + PLAIN, ["timing"], {"a": []}, True),
    "test/web_plain_test.dart": ("@TestOn('browser')\nlibrary;\n\n" + PLAIN, [], {"a": []}, True),
    "test/plain_pg_test.dart": ("@Tags(['pg'])\nlibrary;\n\n" + PLAIN, ["pg"], {"a": []}, False),
}


def timing_tests(package, files):
    return {f"{package}/{path}::{name}"
            for path, (_, lib, tests, _) in files.items()
            for name, tags in tests.items() if "timing" in [*lib, *tags]}


# Evaluates package:test boolean selectors; records every test that ran.
FAKE_RUNNER = r'''#!/usr/bin/env python3
import json, os, re, sys

def evaluate(selector, tags):
    tokens = re.findall(r"\|\||&&|[()!]|[\w-]+", selector)
    position = 0
    def peek():
        return tokens[position] if position < len(tokens) else None
    def take():
        nonlocal position
        position += 1
        return tokens[position - 1]
    def alternative():
        value = conjunction()
        while peek() == "||":
            take(); value = conjunction() or value
        return value
    def conjunction():
        value = unary()
        while peek() == "&&":
            take(); value = unary() and value
        return value
    def unary():
        token = take()
        if token == "!":
            return not unary()
        if token == "(":
            value = alternative(); take(); return value
        return token in tags
    return alternative()

tool = os.path.basename(sys.argv[0])
args = sys.argv[1:]
while args and args[0].startswith("-"):
    args = args[1:]  # global flags such as --no-version-check
for prefix in (["run"], ["pub", "run"]):
    if args[:len(prefix)] == prefix:
        args = args[len(prefix):]
        while args and args[0].startswith("-"):  # VM options such as --enable-asserts
            args = args[2:] if args[0] in ("-D", "--define", "--packages", "--verbosity") else args[1:]
        if args[:1] in (["test"], ["test:test"]):
            args = args[1:]
            break
        raise SystemExit(f"fake runner: not a test command: {sys.argv}")
else:
    if args[:1] != ["test"]:
        raise SystemExit(f"fake runner: not a test command: {sys.argv}")
    args = args[1:]
selections, exclusions, names, patterns, platform, files = [], [], [], [], "vm", []
i = 0
while i < len(args):
    arg = args[i]
    value = args[i + 1] if i + 1 < len(args) else None
    if arg in ("-t", "--tags"): selections.append(value); i += 2; continue
    if arg in ("-x", "--exclude-tags"): exclusions.append(value); i += 2; continue
    if arg.startswith(("--tags=", "-t=")): selections.append(arg.split("=", 1)[1])
    elif arg.startswith(("--exclude-tags=", "-x=")): exclusions.append(arg.split("=", 1)[1])
    elif arg in ("--plain-name", "-N"): names.append(value); i += 2; continue
    elif arg.startswith("--plain-name="): names.append(arg.split("=", 1)[1])
    elif arg.startswith("-N"): names.append(arg[2:])
    elif arg in ("--name", "-n"): patterns.append(value); i += 2; continue
    elif arg.startswith("--name="): patterns.append(arg.split("=", 1)[1])
    elif arg.startswith("-n"): patterns.append(arg[2:])
    elif arg in ("-p", "--platform"): platform = value; i += 2; continue
    elif arg in ("-j", "--concurrency", "-r", "--reporter"): i += 2; continue
    elif arg.endswith("_test.dart"): files.append(arg)
    i += 1
if tool == "flutter":
    exclusions = exclusions[-1:]  # Flutter keeps only the last --exclude-tags.
truth = json.load(open(os.environ["FAKE_TRUTH"]))
package = os.path.basename(os.getcwd())
ran = []
for path in files:
    lib, tests, browser = truth[f"{package}/{path}"]
    if browser != (platform == "chrome") or platform == os.environ.get("FAKE_EMPTY_PLATFORM"):
        continue
    for name, own in tests.items():
        tags = set(lib) | set(own)
        if any(not evaluate(s.replace(",", " || "), tags) for s in selections):
            continue
        if any(evaluate(x.replace(",", " || "), tags) for x in exclusions):
            continue
        if any(name != wanted for wanted in names):  # repeated names are ANDed
            continue
        if any(not re.search(pattern, name) for pattern in patterns):
            continue
        ran.append(f"{package}/{path}::{name}")
with open(os.environ["FAKE_LOG"], "a") as log:
    for test in ran:
        log.write(test + "\n")
# Reporter output like `dart test`'s compact reporter: tests listed in
# FAKE_FAIL fail, the last progress line carries the totals.
failing = set(os.environ.get("FAKE_FAIL", "").split())
passed = failed = 0
for test in ran:
    path, name = test.split("/", 1)[1].split("::")
    if test in failing:
        failed += 1
    else:
        passed += 1
    counters = f"+{passed}" + (f" -{failed}" if failed else "")
    suffix = " [E]" if test in failing else ""
    print(f"00:01 {counters}: {path}: {name} ({test}){suffix}", flush=True)
if not ran:
    print("No tests ran.", flush=True)
    sys.exit(79)
counters = f"+{passed}" + (f" -{failed}" if failed else "")
print(f"00:02 {counters}: " + ("Some tests failed." if failed else "All tests passed!"), flush=True)
sys.exit(1 if failed else 0)
'''


class Fixture:
    def __init__(self, case, changed=(), wrapper="exec"):
        temporary = tempfile.TemporaryDirectory(prefix="tentura-timing-")
        case.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        (self.repo / "scripts").mkdir()
        for name in ("run_tests.sh", "test_tags.py", "affected_tests.py", "ci_select_tests.py"):
            shutil.copy2(ROOT / "scripts" / name, self.repo / "scripts" / name)
        if wrapper == "real":
            shutil.copy2(ROOT / "scripts/run_with_test_cleanup.sh",
                         self.repo / "scripts/run_with_test_cleanup.sh")
            shutil.copytree(ROOT / "scripts/test_runner_shims", self.repo / "scripts/test_runner_shims",
                            symlinks=True)
        else:
            # Profiles' own filtering only; RealWrapperTest covers the wrapper.
            self.executable("scripts/run_with_test_cleanup.sh",
                            '#!/bin/bash\nwhile [[ "$1" != -- ]]; do shift; done\nshift\nexec "$@"\n')
        truth = {}
        for package, files in (("server", SERVER), ("client", CLIENT)):
            for path, (source, lib, tests, browser) in files.items():
                self.write(f"packages/{package}/{path}", source)
                truth[f"{package}/{path}"] = [lib, tests, browser]
        for path, source in SERVER_PARTS.items():
            self.write(f"packages/server/{path}", source)
        # Directories without any *_test.dart.
        self.write("packages/client/test/support/browser/runner.mjs", "")
        self.write("packages/server/test/support/helper.dart", "")
        self.write("truth.json", json.dumps(truth))
        self.log = self.repo / "ran.log"
        for tool in ("dart", "flutter"):
            self.executable(f"bin/{tool}", FAKE_RUNNER)
        self.executable("bin/node", "#!/bin/sh\nexit 0\n")  # client-all's browser touch check
        # Only `git diff` answers: the changed files the affected profiles see.
        self.executable("bin/git", "#!/bin/sh\nif [ \"$1\" = diff ]; then printf '%s\\n' "
                        + " ".join(f"'{path}'" for path in changed) + "; fi\n")
        (self.repo / "tmp").mkdir()
        self.env = {**os.environ, "PATH": f"{self.repo / 'bin'}:{os.environ['PATH']}",
                    "LC_ALL": "C", "FAKE_TRUTH": str(self.repo / "truth.json"),
                    "FAKE_LOG": str(self.log), "RUN_TESTS_FRESH": "1"}
        for variable in ("TENTURA_TEST_CHUNK", "TENTURA_TEST_TIMING_SWEEP", "TENTURA_TEST_LANE",
                         "TENTURA_TEST_LOCK_HELD"):
            self.env.pop(variable, None)

    def write(self, path, text):
        target = self.repo / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text)

    def executable(self, path, text):
        self.write(path, text)
        (self.repo / path).chmod(0o755)

    def run(self, *arguments, env=None, merged=False):
        """Runs the profile for real; returns (exit code, output, tests that ran).
        [merged]: stdout and stderr interleaved in one stream, in order."""
        self.log.write_text("")
        result = subprocess.run(
            ["bash", "scripts/run_tests.sh", *arguments], cwd=self.repo, text=True,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT if merged else subprocess.PIPE,
            timeout=60, env={**self.env, **(env or {})})
        return (result.returncode, result.stdout + (result.stderr or ""),
                set(self.log.read_text().split()))


SERVER_TIMING = timing_tests("server", SERVER)
CLIENT_TIMING = timing_tests("client", CLIENT)


class EvidenceCountsTest(unittest.TestCase):
    """Check evidence against the runner log after profile and timing exclusions."""

    def assert_counts(self, output, counts):
        reported = [line for line in output.splitlines() if line.startswith("ALLOY_EVIDENCE")]
        expected = [f"ALLOY_EVIDENCE component={profile} executed={count}"
                    for profile, count in counts.items()]
        self.assertCountEqual(reported, expected, output)

    def test_chunks_sum_all_logged_executions_across_nonempty_batches(self):
        # Keep the perf-only batch empty and give two other batches work.
        with patch.dict(SERVER, {"test/mr_second_test.dart": SERVER["test/mr_plain_test.dart"]}):
            fixture = Fixture(self)
        rc, output, ran = fixture.run("-j", "1", "server-mr", env={"TENTURA_TEST_CHUNK": "1"})
        self.assertEqual(rc, 0, output)
        self.assertGreaterEqual(output.count("[run-tests] dart test"), 2, output)
        self.assertEqual(output.count("All tests passed!"), 2, output)
        logged = fixture.log.read_text().splitlines()
        self.assertCountEqual(logged, ["server/test/mr_plain_test.dart::a",
                                      "server/test/mr_second_test.dart::a"])
        self.assertEqual(len(logged), 2)
        self.assertEqual(len(ran), len(logged))
        self.assert_counts(output, {"server-mr": len(logged)})

    def test_combined_counts_match_each_packages_logged_tests(self):
        for include_mixed in (False, True):
            with self.subTest(include_mixed=include_mixed):
                changed = ["packages/client/test/a_test.dart"]
                expected = {"server/test/mr_plain_test.dart::a", "client/test/a_test.dart::a"}
                if include_mixed:
                    changed.append("packages/client/test/mixed_timing_test.dart")
                    expected.add("client/test/mixed_timing_test.dart::fast")
                fixture = Fixture(self, changed)
                rc, output, ran = fixture.run("server-mr", "client-affected", merged=True)
                self.assertEqual(rc, 0, output)
                self.assertEqual(ran, expected)
                self.assertCountEqual(fixture.log.read_text().splitlines(), expected)
                self.assert_counts(output, {
                    "client-affected": sum(test.startswith("client/") for test in ran),
                    "server-mr": sum(test.startswith("server/") for test in ran),
                })

    def test_retry_counts_each_logged_test_once_even_when_the_failure_runs_twice(self):
        failing = "server/test/unit_test.dart::a"
        for include_extra in (False, True):
            with self.subTest(include_extra=include_extra):
                changed = ["packages/server/test/mixed_timing_test.dart", "packages/server/test/unit_test.dart"]
                expected = {"server/test/mixed_timing_test.dart::fast", failing}
                if include_extra:
                    changed.append("packages/server/test/mentions_timing_test.dart")
                    expected.add("server/test/mentions_timing_test.dart::a")
                fixture = Fixture(self, changed)
                rc, output, ran = fixture.run("-j", "2", "server-affected", env={"FAKE_FAIL": failing})
                self.assertNotEqual(rc, 0, output)
                self.assertIn("retrying 1 failed test files", output)
                self.assertCountEqual(fixture.log.read_text().splitlines(), [*expected, failing])
                self.assertEqual(ran, expected)
                self.assert_counts(output, {"server-affected": len(ran)})

    def test_failed_profile_counts_the_logged_failure(self):
        failing = "server/test/unit_test.dart::a"
        for extra in ([], ["test/mixed_timing_test.dart"]):
            with self.subTest(extra=extra):
                fixture = Fixture(self)
                rc, output, ran = fixture.run("server-files", "test/unit_test.dart", *extra,
                                              env={"FAKE_FAIL": failing})
                self.assertNotEqual(rc, 0, output)
                expected = {failing, "server/test/mixed_timing_test.dart::fast"} if extra else {failing}
                self.assertEqual(ran, expected)
                self.assertCountEqual(fixture.log.read_text().splitlines(), expected)
                self.assert_counts(output, {"server-files": len(ran)})


class BeadProfilesNeverRunTimingTests(unittest.TestCase):
    def assert_ran(self, outcome, expected):
        rc, output, ran = outcome
        self.assertEqual(rc, 0, output)
        self.assertFalse(ran & (SERVER_TIMING | CLIENT_TIMING), output)
        self.assertEqual(ran, expected, output)

    def test_server_unit(self):
        self.assert_ran(Fixture(self).run("-j", "2", "server-unit"), {
            "server/test/unit_test.dart::a", "server/test/mixed_timing_test.dart::fast",
            "server/test/mentions_timing_test.dart::a", "server/test/part_host_test.dart::fast"})

    def test_server_pg_keeps_a_suite_whose_comment_mentions_timing(self):
        self.assert_ran(Fixture(self).run("-j", "2", "server-pg"), {
            "server/test/plain_pg_test.dart::a", "server/test/commented_pg_test.dart::a"})

    def test_server_affected(self):
        changed = [f"packages/server/{path}" for path in SERVER]
        rc, output, ran = Fixture(self, changed).run("-j", "2", "server-affected")
        self.assert_ran((rc, output, ran), ran - SERVER_TIMING)
        self.assertIn("server/test/commented_pg_test.dart::a", ran)
        self.assertIn("server/test/mixed_timing_test.dart::fast", ran)
        for whole in ("whole_timing", "typed_timing", "pg_whole_timing"):
            self.assertIn(f"skipping timing-sensitive suite (timing-sweep / pre-push / CI): "
                          f"packages/server/test/{whole}_test.dart", output)

    def test_only_automatic_selection_can_pass_with_all_timing_suites_filtered(self):
        fixture = Fixture(self, ["packages/server/test/whole_timing_test.dart"])
        rc, output, ran = fixture.run("-j", "2", "server-files", "test/whole_timing_test.dart",
                                      "test/typed_timing_test.dart")
        self.assertNotEqual(rc, 0, output)
        self.assertEqual(ran, set(), output)
        self.assertIn("ALLOY_EVIDENCE component=server-files executed=0", output)
        self.assert_ran(fixture.run("-j", "2", "server-affected"), set())

    def test_client_all(self):
        self.assert_ran(Fixture(self).run("-j", "2", "client-all"), {
            "client/test/a_test.dart::a", "client/test/mixed_timing_test.dart::fast",
            "client/test/plain_pg_test.dart::a"})

    def test_a_callers_exclusion_does_not_replace_the_timing_exclusion(self):
        # Flutter keeps only the last --exclude-tags: `-x timing --exclude-tags
        # pg` would run the timing test. All exclusions merge into one.
        fixture = Fixture(self)
        for option in (["--exclude-tags", "pg"], ["-x", "pg"], ["--exclude-tags=pg"]):
            with self.subTest(option=option):
                self.assert_ran(fixture.run("-j", "2", "client-files", *option,
                                            "test/mixed_timing_test.dart", "test/plain_pg_test.dart"),
                                {"client/test/mixed_timing_test.dart::fast"})
                self.assert_ran(fixture.run("-j", "2", "server-files", *option,
                                            "test/mixed_timing_test.dart", "test/plain_pg_test.dart"),
                                {"server/test/mixed_timing_test.dart::fast"})

    def test_asking_a_files_profile_for_timing_tests_is_refused(self):
        fixture = Fixture(self)
        for profile in ("server-files", "client-files"):
            for option in (["--tags", "timing"], ["-t", "timing"], ["--tags=timing"],
                           ["--tags", "timing || pg"]):
                with self.subTest(profile=profile, option=option):
                    rc, output, ran = fixture.run(profile, *option, "test/mixed_timing_test.dart")
                    self.assertEqual(rc, 2, output)
                    self.assertIn("timing-sweep", output)
                    self.assertEqual(ran, set())


class EmptyBatchesTest(unittest.TestCase):
    def test_every_spelling_of_a_timing_selection_is_refused(self):
        fixture = Fixture(self)
        for profile in ("server-files", "client-files"):
            for option in (["--tag", "timing"], ["--tag=timing"], ["-ttiming"], ["-t=timing"]):
                with self.subTest(profile=profile, option=option):
                    rc, output, ran = fixture.run(profile, *option, "test/mixed_timing_test.dart")
                    self.assertEqual((rc, ran), (2, set()), output)

    def test_an_explicit_selection_that_runs_nothing_fails(self):
        fixture = Fixture(self)
        cases = [
            # A named test in a suite that is wholly timing (dropped).
            ("client-files", "--plain-name", "missing", "test/web_timing_test.dart"),
            ("server-files", "--plain-name", "a", "test/whole_timing_test.dart"),
            # A tag selection that leaves no test.
            ("server-files", "--tags", "pg", "test/unit_test.dart"),
            # Every spelling of a name selection.
            ("server-files", "-Nmissing", "test/unit_test.dart"),
            ("server-files", "-N", "missing", "test/unit_test.dart"),
            ("server-files", "--plain-name=missing", "test/unit_test.dart"),
            ("server-files", "--name", "missing", "test/unit_test.dart"),
            ("server-files", "-n", "missing", "test/unit_test.dart"),
            ("server-files", "-nmissing", "test/unit_test.dart"),
            ("server-files", "--name=missing", "test/unit_test.dart"),
            ("client-files", "-N", "missing", "test/a_test.dart"),
            ("client-files", "--name", "missing", "test/a_test.dart"),
            ("client-files", "-nmissing", "test/a_test.dart"),
            # A directory without suites: no runner at all.
            ("client-files", "--name", "missing", "test/support/browser"),
            ("server-files", "-N", "missing", "test/support"),
        ]
        for case in cases:
            with self.subTest(case=case):
                rc, output, ran = fixture.run(*case)
                self.assertNotEqual(rc, 0, output)
                self.assertEqual(ran, set())

    def test_each_repeated_name_must_match(self):
        rc, output, ran = Fixture(self).run("server-files", "--plain-name", "a", "-N", "missing",
                                            "test/unit_test.dart")
        self.assertNotEqual(rc, 0, output)
        self.assertEqual(ran, {"server/test/unit_test.dart::a"}, output)

    def test_selection_cleanup_removes_only_what_it_created(self):
        # A logging `rm` first on PATH: the selection marker's cleanup must
        # never run with an empty directory (`rm -f -- /ran`), and only
        # remove the run-tests-selection directory the profile made.
        fixture = Fixture(self)
        calls = fixture.repo / "rm.log"
        # Logs first, then delegates to the real rm only when every target
        # is inside the fixture's run-tests-selection directories: a
        # regression this test detects can never delete anything else.
        allowed = f"{fixture.repo / 'tmp'}/run-tests-selection."
        fixture.executable("bin/rm", f'#!/bin/bash\nprintf "%s\\n" "$*" >> "{calls}"\n'
                                     'options=1\n'
                                     'for arg in "$@"; do\n'
                                     '  if (( options )); then\n'
                                     '    [[ "$arg" == -- ]] && { options=0; continue; }\n'
                                     '    [[ "$arg" == -* ]] && continue\n'
                                     '  fi\n'
                                     f'  [[ "$arg" == "{allowed}"?* && "$arg" != *..* ]] || exit 1\n'
                                     'done\n'
                                     'exec /bin/rm "$@"\n')
        # Operands after `--` are checked too, dash or not.
        unrelated = fixture.repo / "-unrelated"
        unrelated.write_text("keep")
        guard = subprocess.run([str(fixture.repo / "bin/rm"), "-f", "--", "-unrelated"],
                               cwd=fixture.repo, capture_output=True)
        self.assertNotEqual(guard.returncode, 0)
        self.assertTrue(unrelated.exists(), "the guard must not reach the real rm")
        for arguments in (("--dry-run", "server-files", "-N", "a", "-N", "b", "test/unit_test.dart"),
                          ("server-files", "-N", "a", "-N", "a", "test/unit_test.dart"),
                          ("--dry-run", "server-files", "-N", "a", "test/unit_test.dart")):
            with self.subTest(arguments=arguments):
                calls.write_text("")
                rc, output, _ = fixture.run(*arguments, env={"TMPDIR": str(fixture.repo / "tmp")})
                self.assertEqual(rc, 0, output)
                for line in calls.read_text().splitlines():
                    paths = [word for word in line.split() if not word.startswith("-")]
                    self.assertTrue(paths, line)
                    for path in paths:
                        self.assertTrue(path.startswith(f"{fixture.repo / 'tmp'}/run-tests-selection."),
                                        f"rm outside the selection directory: {line}")
                if arguments[0] == "--dry-run":
                    self.assertEqual(calls.read_text(), "", "a dry run creates and removes nothing")

    def test_a_selection_spanning_batches_passes_when_one_batch_matches(self):
        fixture = Fixture(self)
        cases = [
            # mr files run in their own batch; the other batch matches nothing.
            (("server-files", "--tags", "mr", "test/mr_plain_test.dart", "test/plain_pg_test.dart"), {},
             {"server/test/mr_plain_test.dart::a"}),
            # One file per chunk: the first chunk matches nothing.
            (("server-files", "--tags", "pg", "test/unit_test.dart", "test/plain_pg_test.dart"),
             {"TENTURA_TEST_CHUNK": "1"}, {"server/test/plain_pg_test.dart::a"}),
            (("server-files", "-N", "fast", "test/unit_test.dart", "test/mixed_timing_test.dart"),
             {"TENTURA_TEST_CHUNK": "1"}, {"server/test/mixed_timing_test.dart::fast"}),
        ]
        for arguments, env, expected in cases:
            with self.subTest(arguments=arguments):
                rc, output, ran = fixture.run("-j", "1", *arguments, env=env)
                self.assertEqual((rc, ran), (0, expected), output)

    def test_an_empty_sweep_fails(self):
        rc, output, ran = Fixture(self).run(
            "timing-sweep", "packages/client/test/web_timing_test.dart",
            env={"FAKE_EMPTY_PLATFORM": "chrome"})
        self.assertNotEqual(rc, 0, output)
        self.assertEqual(ran, set())
        rc, output, ran = Fixture(self).run("timing-sweep", "packages/client/test/a_test.dart")
        self.assertNotEqual(rc, 0, output)
        self.assertIn("timing-sweep selected no timing tests", output)

    def test_an_automatic_batch_left_without_tests_is_skipped(self):
        rc, output, ran = Fixture(self).run("-j", "1", "server-mr", env={"TENTURA_TEST_CHUNK": "1"})
        self.assertEqual(rc, 0, output)
        self.assertEqual(ran, {"server/test/mr_plain_test.dart::a"})
        self.assertIn("no tests left in this batch after the tag filters; skipped", output)

    def test_a_named_test_that_matches_nothing_still_fails(self):
        rc, output, ran = Fixture(self).run("server-files", "--plain-name", "missing",
                                            "test/unit_test.dart")
        self.assertNotEqual(rc, 0, output)
        self.assertEqual(ran, set())


class TimingSweepTest(unittest.TestCase):
    def test_the_sweep_runs_exactly_the_timing_tests_including_browser_suites(self):
        rc, output, ran = Fixture(self).run("-j", "4", "timing-sweep")
        self.assertEqual(rc, 0, output)
        self.assertEqual(ran, SERVER_TIMING | CLIENT_TIMING, output)
        self.assertIn("client/test/web_timing_test.dart::a", ran)  # in Chrome
        self.assertIn("server/test/part_host_test.dart::slow", ran)  # from a part file
        self.assertRegex(output, r"(?m)^\[run-tests\] timing-sweep exclusive MemAvailable=\d+ MiB -j 1$")
        tool_lines = [line for line in output.splitlines()
                      if line.startswith(("[run-tests] dart test", "[run-tests] flutter test"))]
        self.assertEqual(len(tool_lines), 3, tool_lines)
        self.assertTrue(tool_lines[0].startswith("[run-tests] dart test -j 1 "), tool_lines)
        self.assertNotIn("--platform chrome", tool_lines[1])
        self.assertIn("--platform chrome", tool_lines[2])
        for line in tool_lines[1:]:
            self.assertIn(" -j 1 ", line)

    def test_paths_narrow_the_sweep(self):
        rc, output, ran = Fixture(self).run("timing-sweep", "packages/client/test/web_timing_test.dart",
                                            "packages/server/test/mixed_timing_test.dart")
        self.assertEqual(rc, 0, output)
        self.assertEqual(ran, {"client/test/web_timing_test.dart::a",
                               "server/test/mixed_timing_test.dart::slow"})

    def test_the_ci_audit_selects_suites_whose_declaration_is_in_a_part_file(self):
        # The nightly job's own selection commands, run in the fixture.
        audit = (ROOT / ".github/workflows/ci-audit.yml").read_text()
        job = audit[audit.index("  timing-sweep:\n"):audit.index("  report:\n")]
        selections = re.findall(r"(files=\$\(find [\s\S]*?declares timing \.\))", job)
        self.assertEqual(len(selections), 2, job)
        fixture = Fixture(self)
        for package, selection in zip(("server", "client"), selections):
            script = selection.replace("../../scripts/", f"{fixture.repo}/scripts/")
            result = subprocess.run(["bash", "-c", script + '\nprintf "%s\\n" "$files"'],
                                    cwd=fixture.repo / "packages" / package, text=True,
                                    capture_output=True, timeout=30, check=True)
            selected = set(result.stdout.split())
            expected = {path for path, (_, lib, tests, _) in
                        (SERVER if package == "server" else CLIENT).items()
                        if "timing" in lib or any("timing" in tags for tags in tests.values())}
            self.assertEqual(selected, expected, package)
            if package == "server":
                # Declared only in its part file: a literal prefilter on the
                # host file would miss it.
                self.assertIn("test/part_host_test.dart", selected)
        self.assertNotIn("ci_select_tests.py", job)

    def test_the_sweep_is_wired_into_pre_push_ci_audit_and_docs(self):
        self.assertRegex((ROOT / "scripts/prepush_ci_check.sh").read_text(),
                         r"(?m)^check timing-sweep scripts/run_tests\.sh timing-sweep$")
        audit = (ROOT / ".github/workflows/ci-audit.yml").read_text()
        self.assertIn("  timing-sweep:\n", audit)
        job = audit[audit.index("  timing-sweep:\n"):audit.index("  report:\n")]
        self.assertEqual(job.count("python3 ../../scripts/test_tags.py declares timing ."), 2)
        self.assertIn("dart test -j 1 --tags timing --exclude-tags perf,load", job)
        self.assertIn('--platform chrome "${suites[@]}"', job)
        doc = (ROOT / "docs/testing-resource-profile.md").read_text()
        self.assertIn("## Timing-sensitive tests", doc)
        self.assertIn("| `timing-sweep [paths]` |", doc)
        for package in ("server", "client"):
            self.assertRegex((ROOT / f"packages/{package}/dart_test.yaml").read_text(),
                             r"(?m)^  timing:")


class RealWrapperTest(unittest.TestCase):
    """Direct `dart test` / `flutter test` through the cleanup wrapper."""

    def wrapped(self, fixture, package, *command, env=None):
        fixture.log.write_text("")
        result = subprocess.run(
            [str(fixture.repo / "scripts/run_with_test_cleanup.sh"), "--no-lock", "--inactivity", "0",
             "--", *command],
            cwd=fixture.repo / "packages" / package, text=True, capture_output=True, timeout=60,
            env={**fixture.env, "TMPDIR": str(fixture.repo / "tmp"), "SELFTEST_ISOLATED": "1",
                 "TENTURA_TEST_LOCK": "off", "TENTURA_TEST_CLEANUP_SYSTEM_TMP": str(fixture.repo / "tmp"),
                 **(env or {})})
        return result.returncode, result.stdout + result.stderr, set(fixture.log.read_text().split())

    def test_direct_commands_never_run_timing_tests(self):
        fixture = Fixture(self, wrapper="real")
        rc, output, ran = self.wrapped(fixture, "client", "flutter", "test", "--exclude-tags", "pg",
                                       "test/mixed_timing_test.dart", "test/plain_pg_test.dart")
        self.assertEqual((rc, ran), (0, {"client/test/mixed_timing_test.dart::fast"}), output)
        rc, output, ran = self.wrapped(fixture, "server", "dart", "test", "test/mixed_timing_test.dart")
        self.assertEqual((rc, ran), (0, {"server/test/mixed_timing_test.dart::fast"}), output)
        rc, output, ran = self.wrapped(fixture, "server", "dart", "test", "--tags", "timing",
                                       "test/mixed_timing_test.dart")
        self.assertEqual((rc, ran), (2, set()), output)
        self.assertIn("timing-sweep", output)

    def test_nested_and_prefixed_runners_never_run_timing_tests(self):
        # The verifier spells runners many ways; the PATH shims catch all.
        fixture = Fixture(self, wrapper="real")
        for command in (
            ["env", "FOO=1", "flutter", "test", "--exclude-tags", "pg",
             "test/mixed_timing_test.dart", "test/plain_pg_test.dart"],
            ["bash", "-c", "flutter test --exclude-tags pg test/mixed_timing_test.dart "
                           "test/plain_pg_test.dart"],
            ["sh", "-c", "FOO=1 flutter test -x pg test/mixed_timing_test.dart test/plain_pg_test.dart"],
        ):
            with self.subTest(command=command):
                rc, output, ran = self.wrapped(fixture, "client", *command)
                self.assertEqual((rc, ran), (0, {"client/test/mixed_timing_test.dart::fast"}), output)
        rc, output, ran = self.wrapped(fixture, "server", "bash", "-c",
                                       "dart run test test/mixed_timing_test.dart")
        self.assertEqual((rc, ran), (0, {"server/test/mixed_timing_test.dart::fast"}), output)
        for selection in (["--tags", "timing"], ["--tag=timing"], ["-ttiming"], ["-t", "pg || timing"]):
            with self.subTest(selection=selection):
                rc, output, ran = self.wrapped(
                    fixture, "server", "bash", "-c",
                    "dart test " + " ".join(f"'{word}'" for word in selection)
                    + " test/mixed_timing_test.dart")
                self.assertEqual((rc, ran), (2, set()), output)

    def test_a_wrapper_under_another_checkouts_wrapper_reaches_the_real_runner(self):
        fixture = Fixture(self, wrapper="real")
        # What the outer wrapper leaves on PATH for the command it runs.
        path = f"{ROOT / 'scripts/test_runner_shims'}:{fixture.env['PATH']}"
        for command in (["dart", "test", "test/mixed_timing_test.dart"],
                        ["env", "FOO=1", "dart", "test", "test/mixed_timing_test.dart"]):
            with self.subTest(command=command):
                rc, output, ran = self.wrapped(fixture, "server", *command, env={"PATH": path})
                self.assertEqual((rc, ran), (0, {"server/test/mixed_timing_test.dart::fast"}), output)

    def test_common_runner_spellings_never_run_timing_tests(self):
        # Best effort: accidental and common spellings, not crafted ones.
        fixture = Fixture(self, wrapper="real")
        bin_dir = fixture.repo / "bin"
        system_path = f"{bin_dir}:/usr/bin:/bin"
        fast = {"server/test/mixed_timing_test.dart::fast"}
        for command in (
            [str(bin_dir / "dart"), "test", "test/mixed_timing_test.dart"],
            [str(bin_dir / "dart"), "run", "test", "test/mixed_timing_test.dart"],
            ["dart", "run", "test:test", "test/mixed_timing_test.dart"],
            ["dart", "pub", "run", "test", "test/mixed_timing_test.dart"],
            ["flutter", "--no-version-check", "test", "test/mixed_timing_test.dart"],
            ["env", f"PATH={system_path}", "dart", "test", "test/mixed_timing_test.dart"],
            ["bash", "-c", "dart run test:test test/mixed_timing_test.dart"],
            ["bash", "-c", "flutter --no-version-check --suppress-analytics test "
                           "test/mixed_timing_test.dart"],
            ["bash", "-c", f"env PATH={system_path} dart test test/mixed_timing_test.dart"],
            ["bash", "-c", f"env -u FOO PATH={system_path} dart run test test/mixed_timing_test.dart"],
            # VM options between `run` and the executable.
            ["dart", "run", "--enable-asserts", "test", "test/mixed_timing_test.dart"],
            ["bash", "-c", "dart run --enable-vm-service=0 --no-pause-isolates-on-exit -DX=1 "
                           "test:test test/mixed_timing_test.dart"],
        ):
            with self.subTest(command=command):
                rc, output, ran = self.wrapped(fixture, "server", *command)
                self.assertEqual((rc, ran), (0, fast), output)
        for command in (
            [str(bin_dir / "dart"), "run", "test", "--tags", "timing", "test/mixed_timing_test.dart"],
            ["flutter", "--no-version-check", "test", "-ttiming", "test/mixed_timing_test.dart"],
            ["bash", "-c", f"env PATH={system_path} dart test --tags timing test/mixed_timing_test.dart"],
            ["dart", "run", "--enable-asserts", "test", "--tags", "timing", "test/mixed_timing_test.dart"],
            ["bash", "-c", "dart run --observe -D X=1 test --tags timing test/mixed_timing_test.dart"],
        ):
            with self.subTest(command=command):
                rc, output, ran = self.wrapped(fixture, "server", *command)
                self.assertEqual((rc, ran), (2, set()), output)

    def test_the_sweep_marker_lets_timing_tests_through(self):
        fixture = Fixture(self, wrapper="real")
        rc, output, ran = self.wrapped(fixture, "server", "dart", "test", "--tags", "timing",
                                       "test/mixed_timing_test.dart",
                                       env={"TENTURA_TEST_TIMING_SWEEP": "1"})
        self.assertEqual((rc, ran), (0, {"server/test/mixed_timing_test.dart::slow"}), output)


class TagParserTest(unittest.TestCase):
    """scripts/test_tags.py: the one parser for library and declared tags."""

    def tags(self, source, mode="library", parts=None):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "x_test.dart"
            path.write_text(source)
            for name, text in (parts or {}).items():
                (Path(directory) / name).write_text(text)
            if mode == "library":
                return test_tags.library_tags(test_tags._code(path, head=True))
            return test_tags.declared_tags(path)

    def test_library_tags(self):
        cases = {
            "@Tags(['pg'])\nlibrary;\n": {"pg"},
            "@Tags(['pg']) // timing\nlibrary;\n": {"pg"},
            "/* @Tags(['timing']) */\n@Tags(['pg'])\nlibrary;\n": {"pg"},
            "@Tags(<String>['timing'])\nlibrary;\n": {"timing"},
            "@Tags(const <String>[\n  'pg', // comment\n  'timing',\n])\nlibrary;\n": {"pg", "timing"},
            "   @TestOn('vm')\n   @Tags([\"timing\"])\nlibrary;\n": {"timing"},
            "// header\n@Timeout(Duration(minutes: 2))\n@Tags(['timing'])\nlibrary;\n": {"timing"},
            "library;\n\n@Tags(['timing'])\nclass X {}\n": set(),
            "import 'x';\nvoid main() { test('a', () {}, tags: ['timing']); }\n": set(),
        }
        for source, expected in cases.items():
            with self.subTest(source=source):
                self.assertEqual(self.tags(source), expected)

    def test_declared_tags(self):
        cases = {
            "void main() { test('a', () {}, tags: ['timing']); }\n": {"timing"},
            "void main() { test('a', () {}, tags: const <String>['timing']); }\n": {"timing"},
            "void main() { test('a', () {}, tags: 'timing'); }\n": {"timing"},
            "void main() { expect('timing', isNotEmpty); }\n": set(),
            "void main() { final s = \"tags: ['timing']\"; }\n": set(),
            "void main() {\n  // tags: ['timing']\n  test('a', () {});\n}\n": set(),
        }
        for source, expected in cases.items():
            with self.subTest(source=source):
                self.assertEqual(self.tags(source, "declares"), expected)
        self.assertEqual(self.tags("part 'p.dart';\nvoid main() {}\n", "declares",
                                   {"p.dart": "part of 'x_test.dart';\n"
                                              "void f() { test('s', () {}, tags: ['timing']); }\n"}),
                         {"timing"})

    def test_browser_only(self):
        for source, expected in {"@TestOn('browser')\nlibrary;\n": True,
                                 "@Tags(['timing'])\n@TestOn('chrome')\nlibrary;\n": True,
                                 "@TestOn('vm || browser')\nlibrary;\n": False,
                                 "@TestOn('!browser')\nlibrary;\n": False,
                                 "library;\n": False}.items():
            with self.subTest(source=source):
                self.assertEqual(test_tags.browser_only(test_tags.strip_comments(source)), expected)

    def test_exclude_merges_every_exclusion_into_one_selector(self):
        self.assertEqual(
            test_tags.exclude("timing", ["flutter", "test", "-j", "2", "-x", "pg",
                                         "--exclude-tags=a && b", "x_test.dart"]),
            ["flutter", "test", "--exclude-tags", "pg || (a && b) || timing", "-j", "2", "x_test.dart"])
        unchanged = ["dart", "test", "-j", "1", "-x", "perf || timing", "x_test.dart"]
        self.assertEqual(test_tags.exclude("timing", unchanged), unchanged)
        self.assertEqual(test_tags.exclude("timing", ["dart", "analyze"]), ["dart", "analyze"])
        with self.assertRaises(ValueError):
            test_tags.exclude("timing", ["dart", "test", "--tags", "pg && timing"])

    def test_exclude_recognizes_common_runner_spellings(self):
        cases = {
            ("/sdk/bin/dart", "run", "test", "a_test.dart"): 3,
            ("dart", "run", "test:test", "a_test.dart"): 3,
            ("dart", "pub", "run", "test", "a_test.dart"): 4,
            ("flutter", "--no-version-check", "test", "a_test.dart"): 3,
            ("flutter", "--local-engine", "host", "test", "a_test.dart"): 4,
            ("dart", "--enable-experiment=x", "test", "a_test.dart"): 3,
            ("env", "PATH=/sdk/bin:/usr/bin", "dart", "test", "a_test.dart"): 4,
            ("env", "-u", "X", "FOO=1", "--", "/sdk/bin/flutter", "test", "a_test.dart"): 7,
            ("dart", "run", "--enable-asserts", "test", "a_test.dart"): 4,
            ("dart", "run", "--enable-vm-service=8181", "--observe", "-DX=1", "test:test",
             "a_test.dart"): 6,
            ("dart", "run", "-D", "X=1", "--define", "Y=2", "test", "a_test.dart"): 7,
            ("dart", "pub", "run", "--enable-asserts", "test", "a_test.dart"): 5,
        }
        for command, head in cases.items():
            with self.subTest(command=command):
                self.assertEqual(test_tags.exclude("timing", list(command)),
                                 [*command[:head], "--exclude-tags", "timing", *command[head:]])
        for command in (["dart", "run", "build_runner", "build"], ["flutter", "build", "web"],
                        ["env", "FOO=1", "make", "test"], ["dart", "testx"], ["env"], ["dart"]):
            with self.subTest(command=command):
                self.assertEqual(test_tags.exclude("timing", command), command)
        with self.assertRaises(ValueError):
            test_tags.exclude("timing", ["env", "A=1", "/sdk/dart", "run", "test", "-t", "timing"])
        with self.assertRaises(ValueError):
            test_tags.exclude("timing", ["dart", "run", "--enable-asserts", "test", "--tags", "timing"])
        # Options before another executable: not a test runner.
        self.assertEqual(test_tags.exclude("timing", ["dart", "run", "--enable-asserts", "bin/x.dart"]),
                         ["dart", "run", "--enable-asserts", "bin/x.dart"])


if __name__ == "__main__":
    unittest.main()
