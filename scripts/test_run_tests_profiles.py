"""Exercise the fast and affected profiles in a disposable checkout."""

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SERVER_ARCH = ["test/architecture/a_test.dart", "test/architecture/sub/b_test.dart"]
SERVER_RELEASE = [
    "test/client_release_configuration_test.dart",
    "test/compatible_client_release_checks_test.dart",
]
SERVER_PG = "test/architecture/pg_inventory_test.dart"
SERVER_OTHER = "test/other_test.dart"
SERVER_TOOLCHAIN = "test/architecture/analyzer_issue_budget_toolchain_integration_test.dart"
CLIENT_ARCH = ["test/architecture/a_test.dart", "test/architecture/sub/b_test.dart"]
CLIENT_L10N = [
    "test/l10n/badge_localization_cleanup_test.dart",
    "test/l10n/catalog_test.dart",
]
CLIENT_OTHER = "test/features/x_test.dart"

WRAPPER = """#!/usr/bin/env python3
import json
import os
import sys

with open(os.environ['WRAPPER_CALLS'], 'a', encoding='utf-8') as calls:
    print(json.dumps({
        'argv': sys.argv[1:],
        'cwd': os.getcwd(),
        'pg_required': os.environ.get('TENTURA_PG_TESTS_REQUIRED'),
    }), file=calls)
overrides = json.loads(os.environ['STUB_RC_BY_FILE'])
raise SystemExit(next((overrides[arg] for arg in sys.argv[1:] if arg in overrides),
                      int(os.environ['STUB_RC'])))
"""


class FastProfileTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="tentura-fast-profiles-")
        self.addCleanup(temporary.cleanup)
        tmp = Path(temporary.name)
        self.repo = tmp / "repo"
        scripts = self.repo / "scripts"
        scripts.mkdir(parents=True)
        self.runner = scripts / "run_tests.sh"
        for name in ("run_tests.sh", "test_tags.py", "ci_select_tests.py", "affected_tests.py"):
            shutil.copy2(ROOT / "scripts" / name, scripts / name)
        wrapper = scripts / "run_with_test_cleanup.sh"
        wrapper.write_text(WRAPPER, encoding="utf-8")
        wrapper.chmod(0o755)

        for path in SERVER_ARCH + SERVER_RELEASE + [SERVER_OTHER]:
            self.write_test("server", path)
        self.write_test("server", SERVER_PG, "@Tags([\n  'repo-files',\n  'pg',\n])\n")
        self.write_test("server", SERVER_TOOLCHAIN, "@Tags(['toolchain'])\n")
        for path in CLIENT_ARCH + CLIENT_L10N + [CLIENT_OTHER]:
            self.write_test("client", path)

        # Keep the recorder out of Git's working-tree snapshot so a cache
        # regression cannot be masked by the stub changing the tree.
        self.calls_path = tmp / "wrapper.jsonl"
        self.env = {
            **os.environ,
            "WRAPPER_CALLS": str(self.calls_path),
            "XDG_CACHE_HOME": str(tmp / "cache"),
            "RUN_TESTS_GREEN_TTL_MIN": "240",
        }
        for name in ("RUN_TESTS_FRESH", "TENTURA_PG_TESTS_REQUIRED", "ALLOY_GATE_BASE"):
            self.env.pop(name, None)

    def write_test(self, package, path, tags=""):
        fixture = self.repo / "packages" / package / path
        fixture.parent.mkdir(parents=True, exist_ok=True)
        fixture.write_text(
            f"{tags}library;\n"
            "import 'package:test/test.dart';\n"
            "void main() { test('adds integers', () => expect(1 + 1, 2)); }\n",
            encoding="utf-8",
        )

    def invoke(self, profile, *paths, dry_run=False, stub_rc=0, stub_rc_by_file=None, chunk=2):
        options = ["--dry-run"] if dry_run else []
        return subprocess.run(
            ["bash", str(self.runner), *options, "-j", "1", profile, *paths],
            cwd=self.repo,
            env={
                **self.env,
                "STUB_RC": str(stub_rc),
                "STUB_RC_BY_FILE": json.dumps(stub_rc_by_file or {}),
                "TENTURA_TEST_CHUNK": str(chunk),
            },
            capture_output=True,
            text=True,
            timeout=15,
        )

    def git(self, *args):
        return subprocess.run(
            ["git", *args], cwd=self.repo, env=self.env,
            check=True, capture_output=True, text=True, timeout=15,
        ).stdout.strip()

    def wrapper_calls(self):
        if not self.calls_path.exists():
            return []
        return [json.loads(line) for line in self.calls_path.read_text(encoding="utf-8").splitlines()]

    def assert_dry_run_selection(self, result, tool, expected):
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("unknown profile", result.stderr)
        files = [
            arg
            for line in result.stderr.splitlines()
            if line.startswith(f"[run-tests] {tool} test ")
            for arg in line.split()
            if arg.endswith("_test.dart")
        ]
        self.assertEqual(sorted(files), sorted(expected), result.stderr)

    def assert_profile_header(self, result, profile):
        self.assertRegex(result.stderr, rf"(?m)^\[run-tests\] stage 1 serial: {profile}$")
        self.assertRegex(result.stderr, rf"(?m)^\[run-tests\] {profile} \S+ MemAvailable=\d+ MiB -j \d+$")

    def expected_server_fast_files(self):
        # Only named speed-based drops can change this list. In particular,
        # a blanket exclusion of toolchain-tagged files is not a named drop.
        help_result = self.invoke("--help")
        self.assertEqual(help_result.returncode, 0, help_result.stderr)
        candidates = SERVER_ARCH + SERVER_RELEASE + [SERVER_TOOLCHAIN]
        return [
            path for path in candidates
            if not re.search(rf"\b{re.escape(Path(path).name)}\b", help_result.stdout)
        ]

    def test_help_lists_both_wall_times_with_server_fast_at_most_three_minutes(self):
        result = self.invoke("--help")
        self.assertEqual(result.returncode, 0, result.stderr)
        duration_pattern = (
            r"(?<![\w./-])(?P<value>\d+(?:\.\d+)?)\s*"
            r"(?:(?P<minutes>m(?:in(?:ute)?s?)?)\b"
            r"(?:\s+(?P<extra_seconds>\d+(?:\.\d+)?)\s*s(?:ec(?:ond)?s?)?\b)?"
            r"|s(?:ec(?:ond)?s?)?\b)"
        )
        for profile in ("server-fast", "client-fast"):
            with self.subTest(profile=profile):
                entry = re.search(rf"(?m)^\s*{profile}\b[^\n]*", result.stdout)
                self.assertIsNotNone(entry, f"No {profile} entry in --help:\n{result.stdout}")
                duration = re.search(duration_pattern, entry.group())
                self.assertIsNotNone(duration, f"No wall time in help entry: {entry.group()}")
                if profile == "server-fast":
                    seconds = float(duration["value"])
                    if duration["minutes"]:
                        seconds = 60 * seconds + float(duration["extra_seconds"] or 0)
                    self.assertLessEqual(seconds, 180, entry.group())

    def test_server_fast_lists_only_non_pg_architecture_and_release_tests(self):
        # The existing unit profile still includes unrelated unit tests, but
        # not pg- or toolchain-tagged tests.
        unit = self.invoke("server-unit", dry_run=True)
        self.assert_dry_run_selection(unit, "dart", SERVER_ARCH + SERVER_RELEASE + [SERVER_OTHER])

        fast = self.invoke("server-fast", dry_run=True)
        self.assert_dry_run_selection(fast, "dart", self.expected_server_fast_files())
        self.assert_profile_header(fast, "server-fast")

    def test_client_fast_lists_only_architecture_and_localization_tests(self):
        files = self.invoke("client-files", CLIENT_OTHER, dry_run=True)
        self.assert_dry_run_selection(files, "flutter", [CLIENT_OTHER])

        fast = self.invoke("client-fast", dry_run=True)
        self.assert_dry_run_selection(fast, "flutter", CLIENT_ARCH + CLIENT_L10N)
        self.assert_profile_header(fast, "client-fast")

    def test_client_fast_uses_the_remaining_directory_if_one_is_missing(self):
        for missing, expected in (("l10n", CLIENT_ARCH), ("architecture", CLIENT_L10N)):
            with self.subTest(missing=missing):
                directory = self.repo / "packages/client/test" / missing
                # Move rather than empty the directory to exercise a genuinely
                # absent path, and restore it for the other case.
                saved = self.repo.parent / missing
                directory.rename(saved)
                try:
                    result = self.invoke("client-fast", dry_run=True)
                finally:
                    saved.rename(directory)
                self.assert_dry_run_selection(result, "flutter", expected)
                self.assertNotRegex(result.stderr, r"(?i)not found|no such file or directory|does not exist")

    def test_fast_profiles_use_the_cleanup_wrapper_and_propagate_test_failure(self):
        for package, tool, expected in (
            ("server", "dart", self.expected_server_fast_files()),
            ("client", "flutter", CLIENT_ARCH + CLIENT_L10N),
        ):
            for stub_rc in (0, 1):
                with self.subTest(package=package, stub_rc=stub_rc):
                    self.calls_path.write_text("", encoding="utf-8")
                    result = self.invoke(f"{package}-fast", stub_rc=stub_rc)
                    calls = self.wrapper_calls()
                    self.assertTrue(calls, result.stderr)
                    for call in calls:
                        argv = call["argv"]
                        self.assertEqual(argv[:1], ["--timeout"], call)
                        self.assertTrue(argv[1], call)
                        self.assertEqual(argv[2:5], ["--", tool, "test"], call)
                        self.assertEqual(Path(call["cwd"]), self.repo / "packages" / package)
                        if package == "server":
                            self.assertNotEqual(call["pg_required"], "1", call)
                    self.assertCountEqual(
                        [arg for call in calls for arg in call["argv"] if arg.endswith("_test.dart")],
                        expected,
                    )
                    if stub_rc == 0:
                        self.assertEqual(result.returncode, 0, result.stderr)
                    else:
                        self.assertNotEqual(result.returncode, 0, result.stderr)

    def test_fast_profiles_rerun_after_success_without_creating_green_stamps(self):
        self.assertRegex(
            self.runner.read_text(encoding="utf-8"),
            r'(?m)^GREEN_PROFILES=" server-gates client-gates server-unit client-all "$',
        )
        # Seed HEAD and the index solely inside the temporary fixture. An
        # unborn checkout cannot exercise the green cache.
        self.git("init", "-q")
        self.git("add", "-A")
        self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                 "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgsign=false",
                 "commit", "-qm", "Seed fixture")

        for profile in ("server-fast", "client-fast"):
            with self.subTest(profile=profile):
                self.calls_path.write_text("", encoding="utf-8")
                first = self.invoke(profile, chunk=80)
                self.assertEqual(first.returncode, 0, first.stderr)
                initial_calls = self.wrapper_calls()
                self.assertTrue(initial_calls, first.stderr)
                second = self.invoke(profile, chunk=80)
                self.assertEqual(second.returncode, 0, second.stderr)
                self.assertEqual(self.wrapper_calls(), initial_calls * 2, second.stderr)

        for profile in ("server-fast", "client-fast"):
            with self.subTest(stamp=profile):
                stamp = self.git("rev-parse", "--git-path", f"tentura-green-{profile}")
                self.assertFalse((self.repo / stamp).exists(), stamp)

    def seed_and_touch_every_server_test(self):
        self.git("init", "-q")
        self.git("add", "-A")
        self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                 "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgsign=false",
                 "commit", "-qm", "Seed fixture")
        server = self.repo / "packages/server"
        every = sorted(str(f.relative_to(server)) for f in server.rglob("*_test.dart"))
        for path in every:
            with (server / path).open("a", encoding="utf-8") as source:
                source.write("// touched\n")
        return every

    def test_affected_profiles_only_require_a_mount_for_model_suites(self):
        # Exercise the normal affected path, including the duration sorter.
        for name in ("gate_test_durations.py", "gate_test_durations.json"):
            shutil.copy2(ROOT / "scripts" / name, self.repo / "scripts" / name)
        model_suites = ["test/statement_search/n02_native_encoder_test.dart",
                        "test/statement_search/n03_ffi_queue_test.dart",
                        "test/statement_search/v06_reference_scorecard_test.dart",
                        "test/statement_search/i01_runtime_image_test.dart",
                        "test/statement_search/i03_runtime_ci_test.dart",
                        "test/statement_search/v03_relevance_test.dart"]
        canary = "test/statement_search/a01_toolchain_canary_test.dart"
        for suite in model_suites:
            # The relevance suite needs a database as well.
            tags = "'pg', " if suite.endswith("v03_relevance_test.dart") else ""
            self.write_test("server", suite, f"@Tags([{tags}'toolchain', 'repo-files'])\n")
        self.write_test("server", canary, "@Tags(['toolchain'])\n")
        every = self.seed_and_touch_every_server_test()
        fast = self.expected_server_fast_files()
        mount = self.repo.parent / "staged bundle"
        mount.mkdir()
        for directory in (None, mount / "absent", mount):
            self.env.pop("TENTURA_ENCODER_DIR", None)
            if directory is not None:
                self.env["TENTURA_ENCODER_DIR"] = str(directory)
            for profile in ("server-affected", "server-affected-db"):
                result = self.invoke(profile, dry_run=True)
                expected = [path for path in every
                            if profile == "server-affected" or path not in fast]
                if directory != mount:
                    for suite in model_suites:
                        expected.remove(suite)
                        with self.subTest(profile=profile, directory=directory, suite=suite,
                                          check="skip notice"):
                            self.assertRegex(result.stderr + result.stdout,
                                             rf"(?im)^(?=.*skip)(?=.*{re.escape(Path(suite).name)}).*$")
                with self.subTest(profile=profile, directory=directory, check="selected tests"):
                    self.assertIn(canary, expected)
                    self.assert_dry_run_selection(result, "dart", expected)
            for suite in model_suites:
                with self.subTest(profile="server-files", directory=directory, suite=suite):
                    self.assert_dry_run_selection(
                        self.invoke("server-files", suite, dry_run=True), "dart", [suite])
            with self.subTest(profile="server-unit", directory=directory):
                self.assert_dry_run_selection(self.invoke("server-unit", dry_run=True), "dart",
                                              SERVER_ARCH + SERVER_RELEASE + [SERVER_OTHER])

    def test_server_fast_and_server_affected_db_together_run_the_server_affected_selection(self):
        every = self.seed_and_touch_every_server_test()
        affected = self.invoke("server-affected", dry_run=True)
        self.assert_dry_run_selection(affected, "dart", every)
        fast = self.expected_server_fast_files()
        self.assertTrue(fast)
        db = self.invoke("server-affected-db", dry_run=True)
        # The pg-tagged architecture test is not a server-fast file: it stays.
        self.assert_dry_run_selection(db, "dart", [f for f in every if f not in fast])
        self.assertIn(SERVER_PG, [f for f in every if f not in fast])

    def test_server_affected_db_keeps_its_own_green_stamp(self):
        self.seed_and_touch_every_server_test()
        result = self.invoke("server-affected-db", chunk=80)
        self.assertEqual(result.returncode, 0, result.stderr)
        db = self.git("rev-parse", "--git-path", "tentura-affected-green-packages-server-db")
        plain = self.git("rev-parse", "--git-path", "tentura-affected-green-packages-server")
        self.assertTrue((self.repo / db).is_file(), result.stderr)
        # A green server-affected-db never lets server-affected skip anything.
        self.assertFalse((self.repo / plain).exists(), result.stderr)
        self.calls_path.write_text("", encoding="utf-8")
        again = self.invoke("server-affected", chunk=80)
        self.assertEqual(again.returncode, 0, again.stderr)
        self.assertNotIn("nothing changed since the last green", again.stderr)

    def test_server_affected_db_reports_a_timed_out_or_killed_pg_chunk_as_incomplete(self):
        self.seed_and_touch_every_server_test()
        for stub_rc in (124, 137):
            with self.subTest(stub_rc=stub_rc):
                result = self.invoke("server-affected-db", stub_rc_by_file={SERVER_PG: stub_rc})
                self.assertIn("INCOMPLETE: chunk", result.stderr)
                self.assertEqual(result.returncode, 124, result.stderr)

    def test_server_affected_db_propagates_timeouts_from_each_other_batch(self):
        multi_connection = "test/shared_database_test.dart"
        mr = "test/merit_rank_test.dart"
        isolated = "test/memory_growth_test.dart"
        self.write_test("server", multi_connection, "@Tags(['pg', 'multi-connection'])\n")
        self.write_test("server", mr, "@Tags(['pg', 'mr'])\n")
        self.write_test("server", isolated, "@Tags(['pg', 'rss-isolated'])\n")
        self.write_test("server", "test/memory_cleanup_test.dart", "@Tags(['pg', 'rss-isolated'])\n")
        self.seed_and_touch_every_server_test()

        for batch, path in (
            ("unit", SERVER_OTHER),
            ("multi-connection", multi_connection),
            ("mr", mr),
            ("rss-isolated", isolated),
        ):
            with self.subTest(batch=batch):
                self.calls_path.write_text("", encoding="utf-8")
                result = self.invoke("server-affected-db", stub_rc_by_file={path: 124})
                matching_calls = [
                    [arg for arg in call["argv"] if arg.endswith("_test.dart")]
                    for call in self.wrapper_calls() if path in call["argv"]
                ]
                self.assertEqual(len(matching_calls), 1, result.stderr)
                if batch == "rss-isolated":
                    self.assertEqual(matching_calls[0], [path], result.stderr)
                self.assertEqual(result.returncode, 124, result.stderr)

    def test_server_affected_db_prioritizes_timeouts_over_test_failures(self):
        self.seed_and_touch_every_server_test()
        for unit_rc, pg_rc in ((1, 124), (124, 1)):
            with self.subTest(unit_rc=unit_rc, pg_rc=pg_rc):
                self.calls_path.write_text("", encoding="utf-8")
                result = self.invoke(
                    "server-affected-db",
                    stub_rc_by_file={SERVER_OTHER: unit_rc, SERVER_PG: pg_rc},
                )
                calls = self.wrapper_calls()
                unit_calls = [call for call in calls if SERVER_OTHER in call["argv"]]
                pg_calls = [call for call in calls if SERVER_PG in call["argv"]]
                self.assertTrue(unit_calls and pg_calls, result.stderr)
                self.assertTrue(all(call not in pg_calls for call in unit_calls), calls)
                self.assertEqual(result.returncode, 124, result.stderr)

    def test_server_affected_db_reports_ordinary_failures_without_a_failing_file_report(self):
        self.seed_and_touch_every_server_test()
        result = self.invoke("server-affected-db", stub_rc=1)
        called_files = {arg for call in self.wrapper_calls() for arg in call["argv"]}
        self.assertIn(SERVER_OTHER, called_files, result.stderr)
        self.assertIn(SERVER_PG, called_files, result.stderr)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertNotIn("INCOMPLETE", result.stderr)

    def test_server_affected_and_server_files_propagate_incomplete_status(self):
        self.seed_and_touch_every_server_test()
        for profile, paths in (("server-affected", ()), ("server-files", (SERVER_PG,))):
            with self.subTest(profile=profile):
                self.calls_path.write_text("", encoding="utf-8")
                result = self.invoke(profile, *paths, stub_rc=124)
                called_files = [
                    arg for call in self.wrapper_calls() for arg in call["argv"]
                    if arg.endswith("_test.dart")
                ]
                self.assertIn(SERVER_PG, called_files, result.stderr)
                if profile == "server-files":
                    self.assertEqual(called_files, [SERVER_PG], result.stderr)
                self.assertIn("INCOMPLETE: chunk", result.stderr)
                self.assertEqual(result.returncode, 124, result.stderr)

    def stub_selector(self, fail_when):
        """Replace the test-file selector with one exiting 42 when
        `fail_when(argv)` holds (and listing the fixture's files otherwise)."""
        real = self.repo / "scripts/ci_select_tests_real.py"
        selector = self.repo / "scripts/ci_select_tests.py"
        selector.rename(real)
        selector.write_text(
            "import runpy, sys\n"
            f"if {fail_when}:\n"
            "    print('test/architecture/a_test.dart')\n"
            "    sys.exit(42)\n"
            f"sys.argv[0] = {str(real)!r}\n"
            f"runpy.run_path({str(real)!r}, run_name='__main__')\n",
            encoding="utf-8",
        )

    def test_fast_file_discovery_failure_fails_both_split_profiles(self):
        self.seed_and_touch_every_server_test()
        for name, fail_when in (
            ("file discovery", "'--tag' not in sys.argv"),
            ("tag discovery", "'--tag' in sys.argv"),
        ):
            with self.subTest(failing=name):
                self.stub_selector(fail_when)
                try:
                    for profile in ("server-fast", "server-affected-db"):
                        for dry_run in (True, False):
                            self.calls_path.write_text("", encoding="utf-8")
                            result = self.invoke(profile, dry_run=dry_run)
                            self.assertNotEqual(result.returncode, 0, (profile, dry_run, result.stderr))
                            self.assertEqual(self.wrapper_calls(), [], (profile, result.stderr))
                            self.assertNotRegex(result.stderr, r"(?m)^\[run-tests\] dart test ")
                finally:
                    (self.repo / "scripts/ci_select_tests_real.py").replace(
                        self.repo / "scripts/ci_select_tests.py")

    def test_a_chunk_that_did_not_finish_makes_the_fast_run_exit_124(self):
        for stub_rc, expected in ((124, 124), (137, 124), (1, 1)):
            with self.subTest(stub_rc=stub_rc):
                result = self.invoke("server-fast", stub_rc=stub_rc)
                self.assertEqual(result.returncode, expected, result.stderr)
                if expected == 124:
                    self.assertIn("INCOMPLETE: chunk", result.stderr)
                else:
                    self.assertNotIn("INCOMPLETE", result.stderr)

    def test_a_long_discovery_list_arrives_whole_without_a_writable_tmpdir(self):
        # ~1500 files, ~100 KB of names, more than the real server list (~80
        # KB): lines_into passes it through a pipe, never a here-string,
        # which some bash builds write to a temporary file.
        long_names = [f"test/architecture/many/{'x' * 50}_{index:04d}_test.dart" for index in range(1500)]
        for path in long_names:
            self.write_test("server", path)
        readonly = self.repo.parent / "readonly-tmp"
        readonly.mkdir()
        readonly.chmod(0o555)
        self.addCleanup(readonly.chmod, 0o755)
        self.env["TMPDIR"] = str(readonly)
        for profile in ("server-fast", "server-unit"):
            with self.subTest(profile=profile):
                result = self.invoke(profile, dry_run=True, chunk=5000)
                self.assertEqual(result.returncode, 0, result.stderr[-2000:])
                listed = [arg for line in result.stderr.splitlines()
                          if line.startswith("[run-tests] dart test ")
                          for arg in line.split() if arg.endswith("_test.dart")]
                self.assertTrue(set(long_names) <= set(listed), profile)


if __name__ == "__main__":
    unittest.main()
