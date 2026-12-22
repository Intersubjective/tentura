import json
import os
import shlex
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
EXCLUSIONS = ["-x", "perf || load || timing"]


def run_profile_dry_run(*arguments, repo=ROOT, check=True):
    return subprocess.run(
        ["bash", str(repo / "scripts/run_tests.sh"), "--dry-run", "-j", "2", *arguments],
        capture_output=True, text=True, check=check, cwd=repo, timeout=15,
        env={**os.environ, "TENTURA_TEST_CHUNK": "2", "LC_ALL": "C"},
    )


def invoke_dry_run(*files, repo=ROOT, check=True):
    return run_profile_dry_run("server-files", *files, repo=repo, check=check)


def dart_commands(out):
    prefix = "[run-tests] dart test "
    return [
        shlex.split(line.removeprefix(prefix).split(" (timeout ", 1)[0])
        for line in out.splitlines()
        if line.startswith(prefix)
    ]


def dry_run(*files, repo=ROOT):
    return dart_commands(invoke_dry_run(*files, repo=repo).stderr)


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


class ServerFilesOptionsTest(unittest.TestCase):
    def test_name_filter_and_reporter_reach_dart_without_file_scan_errors(self):
        test_name = "an invite claim keeps its row locked and uncommitted until release"
        name_filter = f"--plain-name={test_name}"
        with tempfile.TemporaryDirectory() as temporary:
            repo = Path(temporary)
            scripts = repo / "scripts"
            scripts.mkdir()
            shutil.copy2(ROOT / "scripts/run_tests.sh", scripts / "run_tests.sh")
            shutil.copy2(ROOT / "scripts/test_tags.py", scripts / "test_tags.py")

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
                    "server-files", NORMAL, name_filter, "--reporter", "expanded",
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
        self.assertNotRegex(result.stderr, r"(?m)^awk:")
        calls = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(calls, [[
            "test", "-j", "2", *EXCLUSIONS,
            name_filter, "--reporter", "expanded", NORMAL,
        ]])


class ServerFilesExecutionTest(unittest.TestCase):
    def test_explicit_toolchain_file_must_run_at_least_one_test(self):
        # Exercise Dart's actual no-match result and the profile's tag-filter
        # handling. server-files owns the cleanup wrapper for both invocations.
        canary = "test/statement_search/a01_toolchain_canary_test.dart"

        def run(*options):
            return subprocess.run(
                ["scripts/run_tests.sh", "server-files", canary, *options],
                cwd=ROOT, capture_output=True, text=True, timeout=600,
            )

        selected = run()
        self.assertEqual(selected.returncode, 0, selected.stdout + selected.stderr)
        self.assertIn("ALLOY_EVIDENCE component=server-files executed=1\n", selected.stderr)

        filtered = run("--exclude-tags", "toolchain")
        self.assertIn("ALLOY_EVIDENCE component=server-files executed=0\n", filtered.stderr)
        self.assertNotEqual(filtered.returncode, 0, filtered.stdout + filtered.stderr)


class ServerFilesDirectorySelectionTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        scripts = self.repo / "scripts"
        scripts.mkdir()
        shutil.copy2(ROOT / "scripts/run_tests.sh", scripts / "run_tests.sh")
        shutil.copy2(ROOT / "scripts/test_tags.py", scripts / "test_tags.py")
        (self.repo / "packages/server/test").mkdir(parents=True)

    def write_test_source(self, path, *tags):
        target = self.repo / "packages/server" / path
        target.parent.mkdir(parents=True, exist_ok=True)
        header = f"@Tags({list(tags)!r})\n" if tags else ""
        target.write_text(f"{header}library;\n")

    def test_client_overlap_preserves_meritrank_file_chunks(self):
        (self.repo / "packages/client").mkdir()
        selector = "scripts/ci_select_tests.py"
        shutil.copy2(ROOT / selector, self.repo / selector)
        files = [f"test/selection_{index}_test.dart" for index in range(5)]
        for path in files:
            self.write_test_source(path, "pg", "mr")
        flags = ["-j", "1", "--tags", "mr", *EXCLUSIONS]
        serial = dart_commands(run_profile_dry_run("server-mr", repo=self.repo).stderr)
        self.assertEqual(serial, [
            [*flags, *files[:2]], [*flags, *files[2:4]], [*flags, files[4]],
        ])
        paired = run_profile_dry_run("server-mr", "client-all", repo=self.repo).stderr
        self.assertEqual(dart_commands(paired), serial, paired)
        self.assertIn("flutter test ", paired)
        self.assertRegex(paired, r"(?m)\bstage\s+\d+\s+(?:parallel|concurrent)\s*:[^\n]*\bserver-mr\b[^\n]*\bclient-all\b")

    def test_directory_selection_requires_an_existing_path_and_expands_sorted_test_files(self):
        directory = "test/selected"
        missing = invoke_dry_run(directory, repo=self.repo, check=False)
        self.assertEqual(missing.returncode, 2, missing.stderr)
        self.assertIn(f"malformed command: test path not found: {directory}\n", missing.stderr)
        self.assertNotIn("dart test ", missing.stderr + missing.stdout)

        first = f"{directory}/a_test.dart"
        nested = f"{directory}/nested/deeper/b_test.dart"
        last = f"{directory}/z_test.dart"
        for path in (last, nested, f"{directory}/nested/helper.dart", first):
            self.write_test_source(path)

        shared_options = ["-j", "2", *EXCLUSIONS]
        selected_paths = []
        for command in dry_run(directory, repo=self.repo):
            self.assertEqual(command[:len(shared_options)], shared_options)
            selected_paths.extend(command[len(shared_options):])
        self.assertEqual(selected_paths, [first, nested, last])

    def test_directory_and_explicit_selection_classify_tagged_tests_identically(self):
        directory = "test/selected"
        isolated = f"{directory}/isolated_test.dart"
        mr = f"{directory}/mr_test.dart"
        plain = f"{directory}/plain_test.dart"
        self.write_test_source(isolated, "pg", "multi-connection", "rss-isolated")
        self.write_test_source(mr, "pg", "mr")
        self.write_test_source(plain)

        explicit = dry_run(isolated, mr, plain, repo=self.repo)
        self.assertEqual(
            explicit,
            [
                ["-j", "2", *EXCLUSIONS, plain],
                ["-j", "1", *EXCLUSIONS, mr],
                ["-j", "1", *EXCLUSIONS, isolated],
            ],
        )
        self.assertEqual(dry_run(directory, repo=self.repo), explicit)

    def test_multiple_directories_and_an_explicit_file_join_their_tagged_runs(self):
        plain = "test/selected/plain_test.dart"
        mr = "test/also_selected/mr_test.dart"
        outside = "test/outside_test.dart"
        self.write_test_source(plain)
        self.write_test_source(mr, "pg", "mr")
        self.write_test_source(outside, "pg", "rss-isolated")

        self.assertEqual(
            dry_run("test/selected", outside, "test/also_selected", repo=self.repo),
            [
                ["-j", "2", *EXCLUSIONS, plain],
                ["-j", "1", *EXCLUSIONS, mr],
                ["-j", "1", *EXCLUSIONS, outside],
            ],
        )


if __name__ == "__main__":
    unittest.main()
