"""Affected profiles select changed tests and schedule them in batches."""

import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import unittest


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

    def test_large_client_selection_runs_all_vm_files_and_native_test(self):
        for name in ("gen_test_bundles.py", "ci_select_tests.py"):
            shutil.copy2(ROOT / "scripts" / name, self.repo / "scripts" / name)
        self.write("scripts/ci_test_durations.json", '{"client": {}}')
        self.write("packages/client/pubspec.yaml", "dev_dependencies:\n  flutter_test:\n")
        for number in range(80):
            self.write(
                f"packages/client/test/bulk_{number}_test.dart",
                "import 'package:tentura/a.dart';\nvoid main() {}\n",
            )
        native = "test/features/constellation/constellation_overlapping_dot_browser_touch_test.dart"
        self.write(
            f"packages/client/{native}",
            "import 'package:tentura/a.dart';\nvoid main() {}\n",
        )
        self.write(
            "scripts/run_with_test_cleanup.sh",
            '#!/bin/sh\nshift 3\nexec "$@"\n',
        )
        self.write(
            "bin/flutter",
            """#!/usr/bin/env python3
import re
import subprocess
import sys
from pathlib import Path
discovered = set(subprocess.check_output(
    [sys.executable, '../../scripts/ci_select_tests.py', 'test'], text=True,
).splitlines())
for arg in sys.argv[1:]:
    if not arg.endswith('_test.dart'):
        continue
    names = re.findall(r"group\\('([^']+)'", Path(arg).read_text())
    if names:
        print('BUNDLE', arg)
        if arg in discovered:
            print('DISCOVERED', arg)
    for name in names or [arg]:
        print('VM', name)
""",
        )
        self.write("bin/node", '#!/bin/sh\nprintf "BROWSER %s\\n" "$@"\n')
        result = subprocess.run(
            ["bash", "scripts/run_tests.sh", "-j", "2", "client-affected"],
            cwd=self.repo, text=True, capture_output=True, timeout=30, check=True,
            env={**os.environ, "PATH": f"{self.repo / 'bin'}:{os.environ['PATH']}"},
        )
        lines = result.stdout.splitlines()
        self.assertTrue(any(line.startswith("BUNDLE ") for line in lines), result.stdout)
        self.assertFalse(any(line.startswith("DISCOVERED ") for line in lines), result.stdout)
        self.assertCountEqual(
            [line.removeprefix("VM ") for line in lines if line.startswith("VM ")],
            [f"test/{name}_test.dart" for name in ("a", "b", "c", "via")]
            + [f"test/bulk_{number}_test.dart" for number in range(80)],
        )
        self.assertEqual(
            [line for line in lines if line.startswith("BROWSER ")],
            ["BROWSER test/support/browser/run_overlapping_dot_touch.mjs"],
        )
        self.assertFalse(any((self.repo / "packages/client/test/.dart_tool").glob("affected.*")))


class ServerAffectedSchedulingTest(unittest.TestCase):
    def assert_batches(self, fixtures, expected):
        with tempfile.TemporaryDirectory(prefix="tentura-server-affected-") as directory:
            repo = Path(directory)
            (repo / "scripts").mkdir()
            for name in ("run_tests.sh", "affected_tests.py", "ci_select_tests.py"):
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
                    "TENTURA_TEST_CHUNK": "80",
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

    def test_group_tagged_multi_connection_runs_serially_beside_parallel_unit_batch(self):
        multi_connection = "test/concurrent_query_test.dart"
        units = ("test/format_test.dart", "test/parse_test.dart")
        self.assert_batches(
            {
                multi_connection: self.group_test(", tags: ['multi-connection']"),
                **{unit: self.group_test() for unit in units},
            },
            [("1", (multi_connection,)), ("2", units)],
        )

    def test_contention_contract_runs_alone_beside_postgres_and_unit_batches(self):
        contention = "test/data/database/main_db_scope_contention_contract_test.dart"
        unit = "test/format_test.dart"
        server = ROOT / "packages/server"
        self.assert_batches(
            {
                contention: (server / contention).read_text(),
                ORDINARY_PG_TEST: (server / ORDINARY_PG_TEST).read_text(),
                unit: self.group_test(),
            },
            [("1", (contention,)), ("2", (ORDINARY_PG_TEST,)), ("2", (unit,))],
        )


if __name__ == "__main__":
    unittest.main()
