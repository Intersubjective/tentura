"""Affected profiles select changed tests and schedule them in batches."""

import os
from itertools import takewhile
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import unittest

if __package__:
    from .test_support.gate_retry import run_gate
else:
    from test_support.gate_retry import run_gate


ROOT = Path(__file__).resolve().parents[1]
LIBS = ("lib/a.dart", "lib/b.dart", "lib/c.dart")
ORDINARY_PG_TEST = "test/data/database/attention_cutover_schema_pg_test.dart"


class AffectedTestsTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="tentura-affected-")
        self.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        (self.repo / "scripts").mkdir()
        shutil.copy2(ROOT / "scripts/run_tests.sh", self.repo / "scripts/run_tests.sh")
        shutil.copy2(ROOT / "scripts/test_tags.py", self.repo / "scripts/test_tags.py")
        shutil.copy2(ROOT / "scripts/affected_tests.py", self.repo / "scripts/affected_tests.py")
        self.write("bin/git", "#!/bin/sh\n" + "".join(
            f"[ \"$1\" = diff ] && echo packages/client/{lib}\n" for lib in LIBS)
            + "exit 0\n")
        for name in "abc":
            self.write(f"packages/client/lib/{name}.dart", "library;\n")
            self.write(
                f"packages/client/test/{name}_test.dart",
                f"import 'package:tentura/{name}.dart';\n")
        self.write("packages/client/test/other_test.dart", "import 'package:tentura/z.dart';\n")
        # Reaches a.dart only through lib/via.dart.
        self.write("packages/client/lib/via.dart", "export 'a.dart';\n")
        self.write("packages/client/test/via_test.dart", "import 'package:tentura/via.dart';\n")

    def write(self, path, contents):
        target = self.repo / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(contents)
        target.chmod(0o755)

    def test_each_changed_lib_selects_its_importers(self):
        result = subprocess.run(
            ["bash", str(self.repo / "scripts/run_tests.sh"), "--dry-run", "client-affected"],
            cwd=self.repo, text=True, capture_output=True, timeout=30,
            env={**os.environ, "PATH": f"{self.repo / 'bin'}:{os.environ['PATH']}"},
        )
        output = result.stdout + result.stderr
        for name in ("a", "b", "c", "via"):
            self.assertIn(f"test/{name}_test.dart", output, output)
        self.assertNotIn("other_test.dart", output)


class ServerAffectedSchedulingTest(unittest.TestCase):
    def assert_batches(self, fixtures, expected, chunk="80"):
        with tempfile.TemporaryDirectory(prefix="tentura-server-affected-") as directory:
            repo = Path(directory)
            (repo / "scripts").mkdir()
            for name in ("run_tests.sh", "test_tags.py", "affected_tests.py", "ci_select_tests.py"):
                shutil.copy2(ROOT / "scripts" / name, repo / "scripts" / name)

            changed = []
            for path, source in fixtures.items():
                relative_path = f"packages/server/{path}"
                target = repo / relative_path
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(source)
                changed.append(relative_path)

            # Supply only the changed paths. The real selector reads the fixtures.
            git = repo / "bin/git"
            git.parent.mkdir()
            git.write_text(
                "#!/bin/sh\n"
                f"if [ \"$1\" = diff ]; then printf '%s\\n' {shlex.join(changed)}; fi\n"
            )
            git.chmod(0o755)
            result = subprocess.run(
                ["bash", "scripts/run_tests.sh", "--dry-run", "-j", "2", "server-affected"],
                cwd=repo, text=True, capture_output=True, timeout=30, check=True,
                env={
                    **os.environ,
                    "PATH": f"{git.parent}:{os.environ['PATH']}",
                    "TENTURA_TEST_CHUNK": chunk,
                },
            )

        prefix = "[run-tests] dart test "
        batches = []
        for line in result.stderr.splitlines():
            if line.startswith(prefix):
                args = shlex.split(line.removeprefix(prefix).split(" (timeout ", 1)[0])
                files = tuple(sorted(arg for arg in args if arg.endswith("_test.dart")))
                batches.append((args[args.index("-j") + 1], files))
        self.assertCountEqual(batches, expected, result.stderr)

    @staticmethod
    def group_test(tags=""):
        return (
            "import 'package:test/test.dart';\n\n"
            "void main() {\n"
            "  group('Examples', () {\n"
            "    test('compares values', () => expect(1, equals(1)));\n"
            f"  }}{tags});\n"
            "}\n"
        )

    def test_group_tagged_postgres_file_joins_the_postgres_batch(self):
        pg = "test/query_test.dart"
        unit = "test/format_test.dart"
        # A library-tagged PostgreSQL file identifies its lane by co-scheduling.
        ordinary_pg_source = (ROOT / "packages/server" / ORDINARY_PG_TEST).read_text()
        self.assert_batches(
            {
                pg: self.group_test(", tags: ['pg']"),
                ORDINARY_PG_TEST: ordinary_pg_source,
                unit: self.group_test(),
            },
            [("2", (ORDINARY_PG_TEST, pg)), ("2", (unit,))],
        )

    def test_group_tagged_multi_connection_runs_in_its_own_batch_beside_unit_batch(self):
        multi_connection = "test/concurrent_query_test.dart"
        units = ("test/format_test.dart", "test/parse_test.dart")
        self.assert_batches(
            {
                multi_connection: self.group_test(", tags: ['multi-connection']"),
                **{unit: self.group_test() for unit in units},
            },
            [("2", (multi_connection,)), ("2", units)],
        )

    def test_meritrank_files_run_in_bounded_chunks(self):
        # One `dart test` call keeps every compiled kernel in the RAM-backed TMPDIR.
        files = ("test/a_mr_test.dart", "test/b_mr_test.dart", "test/c_mr_test.dart")
        self.assert_batches(
            {path: self.group_test(", tags: ['mr']") for path in files},
            [("1", files[:2]), ("1", files[2:])],
            chunk="2",
        )

    def test_contention_contract_runs_apart_from_postgres_and_unit_batches(self):
        contention = "test/data/database/main_db_scope_contention_contract_test.dart"
        unit = "test/format_test.dart"
        server = ROOT / "packages/server"
        self.assert_batches(
            {
                contention: (server / contention).read_text(),
                ORDINARY_PG_TEST: (server / ORDINARY_PG_TEST).read_text(),
                unit: self.group_test(),
            },
            [("2", (contention,)), ("2", (ORDINARY_PG_TEST,)), ("2", (unit,))],
        )


class GateBaseTest(unittest.TestCase):
    SCRIPTS = ("run_tests.sh", "test_tags.py", "affected_tests.py", "ci_select_tests.py")

    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="tentura-affected-range-")
        self.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        self.env = os.environ.copy()
        for name in ("ALLOY_GATE_BASE", "AFFECTED_FULL"):
            self.env.pop(name, None)
        self.env.update(
            GIT_CONFIG_GLOBAL=os.devnull,
            GIT_CONFIG_SYSTEM=os.devnull,
            GIT_AUTHOR_NAME="Affected Test",
            GIT_AUTHOR_EMAIL="affected@example.invalid",
            GIT_COMMITTER_NAME="Affected Test",
            GIT_COMMITTER_EMAIL="affected@example.invalid",
            XDG_CACHE_HOME=str(self.repo / ".cache"),
        )
        self.git("init", "--quiet", "--initial-branch=main")
        # The fixture has the same tracked inputs whichever script version runs.
        self.write(".gitignore", "/scripts/\n/.cache/\n")
        (self.repo / "scripts").mkdir()
        for name in self.SCRIPTS:
            shutil.copy2(ROOT / "scripts" / name, self.repo / "scripts" / name)
        for package, import_prefix in (("client", "tentura"), ("server", "tentura_server")):
            for name in ("a", "b", "c", "d", "other"):
                self.write(f"packages/{package}/lib/{name}.dart", "const value = 0;\n")
                self.write(
                    f"packages/{package}/test/{name}_test.dart",
                    f"import 'package:{import_prefix}/{name}.dart';\n",
                )
        self.write("packages/client/lib/via.dart", "export 'a.dart';\n")
        self.write("packages/client/test/via_test.dart", "import 'package:tentura/via.dart';\n")
        self.commit("Add independent test importers")
        self.base = self.git("rev-parse", "HEAD")

    def write(self, path, source):
        target = self.repo / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(source)

    def git(self, *args):
        return subprocess.run(
            ["git", *args], cwd=self.repo, env=self.env, check=True,
            text=True, capture_output=True, timeout=30,
        ).stdout.strip()

    def commit(self, message):
        self.git("add", "--all")
        self.git("commit", "--quiet", "-m", message)

    def change_lib(self, package, name):
        self.write(f"packages/{package}/lib/{name}.dart", "const value = 1;\n")

    def commit_range(self, package):
        for name in "abc":
            self.change_lib(package, name)
            self.commit(f"Change {name}.dart")

    def command(self, args, base=None):
        env = self.env.copy()
        if base is not None:
            env["ALLOY_GATE_BASE"] = base
        return subprocess.run(
            args, cwd=self.repo, env=env, capture_output=True, timeout=30,
        )

    def dry_run(self, package, base=None):
        return self.command(
            ["bash", "scripts/run_tests.sh", "--dry-run", f"{package}-affected"], base,
        )

    def selected_tests(self, result, runner):
        stderr = result.stderr.decode()
        self.assertEqual(result.returncode, 0, stderr)
        prefix = f"[run-tests] {runner} test "
        return {
            arg
            for line in stderr.splitlines()
            if line.startswith(prefix)
            for arg in shlex.split(line.removeprefix(prefix))
            if arg.endswith("_test.dart")
        }

    def assert_selected(self, result, runner, *names):
        self.assertEqual(
            self.selected_tests(result, runner),
            {f"test/{name}_test.dart" for name in names},
            result.stderr.decode(),
        )

    def assert_same_output(self, actual, expected):
        self.assertEqual(
            (actual.returncode, actual.stdout, actual.stderr),
            (expected.returncode, expected.stdout, expected.stderr),
        )

    def test_client_selects_commit_range_only_with_configured_base(self):
        # A remote-tracking ref behind HEAD must not become an implicit base.
        self.git("update-ref", "refs/remotes/origin/main", self.base)
        self.commit_range("client")
        current = self.dry_run("client")
        selector_command = ["python3", "scripts/affected_tests.py", "packages/client"]
        current_selector = self.command(selector_command)
        with self.subTest(base="commit sha"):
            self.assert_selected(
                self.dry_run("client", self.base), "flutter", "a", "b", "c", "via",
            )
        with self.subTest(base="empty"):
            self.assert_same_output(self.dry_run("client", ""), current)
            self.assert_same_output(self.command(selector_command, ""), current_selector)
        with self.subTest(base="unset"):
            # With a clean working tree, the default HEAD comparison selects
            # nothing. Assert the behavior, not a historical runner's logs.
            self.assert_selected(current, "flutter")
            self.assertIn(b"no affected client tests", current.stderr)
            self.assertEqual(current_selector.returncode, 0, current_selector.stderr)
            self.assertEqual(current_selector.stdout, b"")

    def test_server_affected_retries_only_the_failed_importer(self):
        self.change_lib("server", "a")
        self.change_lib("server", "b")
        a, b = "test/a_test.dart", "test/b_test.dart"
        result, calls = run_gate(self.repo, "server-affected", {b: "once"}, env=self.env)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(calls, [[a, b], [b]], result.stdout)
        self.assertEqual(result.stdout.splitlines().count(
            f"[run-tests] flaky (passed on retry): {b}"), 1, result.stdout)

    def test_server_selects_commit_range_only_with_configured_base(self):
        self.commit_range("server")
        with self.subTest(base="commit sha"):
            self.assert_selected(self.dry_run("server", self.base), "dart", "a", "b", "c")
        with self.subTest(base="empty"):
            unset = self.dry_run("server")
            self.assert_selected(unset, "dart")
            self.assert_same_output(self.dry_run("server", ""), unset)

            self.change_lib("server", "d")
            self.assert_selected(self.dry_run("server", ""), "dart", "d")
            selector_command = ["python3", "scripts/affected_tests.py", "packages/server"]
            unset_selector = self.command(selector_command)
            self.assertEqual(unset_selector.returncode, 0, unset_selector.stderr)
            self.assertEqual(unset_selector.stdout, b"test/d_test.dart\n")
            self.assert_same_output(self.command(selector_command, ""), unset_selector)

    def test_named_ref_selects_the_same_tests_as_its_commit_sha(self):
        self.commit_range("client")
        ref = "refs/alloy/gate-green"
        self.git("update-ref", ref, self.base)
        by_ref = self.dry_run("client", ref)
        self.assertEqual(
            self.selected_tests(by_ref, "flutter"),
            self.selected_tests(self.dry_run("client", self.base), "flutter"),
        )
        self.assert_selected(by_ref, "flutter", "a", "b", "c", "via")

    def test_range_selection_includes_uncommitted_edits_and_untracked_tests(self):
        self.commit_range("client")
        self.change_lib("client", "d")
        self.write("packages/client/test/new_test.dart", "void main() {}\n")
        self.assert_selected(self.dry_run("client"), "flutter", "d", "new")
        self.assert_selected(
            self.dry_run("client", self.base), "flutter", "a", "b", "c", "via", "d", "new",
        )

    def test_invalid_base_reports_its_value_before_scheduling_tests(self):
        self.commit_range("client")
        self.change_lib("server", "d")
        self.change_lib("client", "d")
        for package in ("client", "server"):
            for base in ("refs/alloy/does-not-exist", "deadbeef"):
                with self.subTest(package=package, base=base):
                    result = self.dry_run(package, base)
                    self.assertNotEqual(result.returncode, 0, result.stderr.decode())
                    self.assertIn(b"ALLOY_GATE_BASE", result.stderr)
                    self.assertIn(base.encode(), result.stderr)
                    self.assertNotRegex(
                        result.stdout + result.stderr, rb"\b(?:flutter|dart) test\b",
                    )

    def test_merge_range_selects_importers_from_both_parents(self):
        self.git("switch", "--quiet", "--create", "side")
        self.change_lib("client", "b")
        self.commit("Change b.dart on the side branch")
        self.git("switch", "--quiet", "main")
        self.change_lib("client", "a")
        self.commit("Change a.dart on the main branch")
        self.git("merge", "--quiet", "--no-ff", "-m", "Merge side branch", "side")
        self.assert_selected(self.dry_run("client", self.base), "flutter", "a", "b", "via")

    def test_batch_range_selects_tests_after_a_green_run_on_the_same_head(self):
        self.commit_range("client")
        snapshot = self.command(["python3", "scripts/affected_tests.py", "--snapshot"])
        self.assertEqual(snapshot.returncode, 0, snapshot.stderr)
        tree = snapshot.stdout.decode().strip()
        self.assertEqual(tree, self.git("rev-parse", "HEAD^{tree}"))
        path = self.git("rev-parse", "--git-path", "tentura-affected-green-packages-client")
        # The last field is the green run's executed test count; any number will do.
        self.write(path, f"{self.git('rev-parse', 'HEAD')} {tree} 7\n")

        message = b"nothing changed since the last green affected run"
        self.assertIn(message, self.dry_run("client").stderr)
        result = self.dry_run("client", self.base)
        self.assertNotIn(message, result.stderr)
        self.assert_selected(result, "flutter", "a", "b", "c", "via")


class AffectedProfileDocumentationTest(unittest.TestCase):
    def test_gate_base_is_listed_in_operator_documentation(self):
        guide = (ROOT / "docs/testing-resource-profile.md").read_text()
        script = (ROOT / "scripts/run_tests.sh").read_text()
        header = "\n".join(takewhile(
            lambda line: not line.strip() or line.lstrip().startswith("#"),
            script.splitlines(),
        ))
        self.assertTrue(
            "ALLOY_GATE_BASE" in guide or "ALLOY_GATE_BASE" in header,
            "Describe ALLOY_GATE_BASE in the testing resource profile or runner header",
        )


if __name__ == "__main__":
    unittest.main()
