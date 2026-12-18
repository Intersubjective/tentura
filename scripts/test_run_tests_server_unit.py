"""Server unit test discovery through the public test runner."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


class ServerUnitDiscoveryTest(unittest.TestCase):
    def test_schedules_each_unit_test_once_when_ci_bundles_exist(self):
        with tempfile.TemporaryDirectory(prefix="tentura-server-unit-") as temporary:
            repo = Path(temporary)
            scripts = repo / "scripts"
            scripts.mkdir()
            for name in ("run_tests.sh", "test_tags.py", "ci_select_tests.py", "gen_test_bundles.py"):
                shutil.copy2(ROOT / "scripts" / name, scripts / name)

            package = repo / "packages/server"
            unit_test = "test/web_shutdown_test.dart"
            fixture = package / unit_test
            fixture.parent.mkdir(parents=True)
            (package / "pubspec.yaml").write_text("name: fixture\n", encoding="utf-8")
            fixture.write_text(
                "import 'package:test/test.dart';\n"
                "void main() { test('shuts down', () => expect(true, isTrue)); }\n",
                encoding="utf-8",
            )

            generated = subprocess.run(
                [sys.executable, str(scripts / "gen_test_bundles.py"), "."],
                cwd=package,
                text=True,
                capture_output=True,
                timeout=15,
            )
            self.assertEqual(generated.returncode, 0, generated.stderr)
            bundle, = generated.stdout.splitlines()
            self.assertIn(f"../{fixture.name}", (package / bundle).read_text(encoding="utf-8"))

            result = subprocess.run(
                ["bash", "scripts/run_tests.sh", "--dry-run", "-j", "1", "server-unit"],
                cwd=repo,
                env={**os.environ, "TENTURA_TEST_CHUNK": "1"},
                text=True,
                capture_output=True,
                timeout=15,
            )

        self.assertEqual(result.returncode, 0, result.stderr)
        scheduled = [
            argument
            for line in result.stderr.splitlines()
            if line.startswith("[run-tests] dart test ")
            for argument in line.split()
            if argument.endswith("_test.dart")
        ]
        self.assertEqual(scheduled, [unit_test], result.stderr)

    def test_schedules_unit_tests_in_a_checkout_with_only_untagged_tests(self):
        with tempfile.TemporaryDirectory(prefix="tentura-server-unit-") as temporary:
            repo = Path(temporary)
            scripts = repo / "scripts"
            scripts.mkdir()
            for name in ("run_tests.sh", "test_tags.py", "ci_select_tests.py"):
                shutil.copy2(ROOT / "scripts" / name, scripts / name)

            unit_test = "test/addition_test.dart"
            fixture = repo / "packages/server" / unit_test
            fixture.parent.mkdir(parents=True)
            fixture.write_text(
                "import 'package:test/test.dart';\n"
                "void main() { test('adds integers', () => expect(1 + 1, 2)); }\n",
                encoding="utf-8",
            )

            result = subprocess.run(
                ["bash", "scripts/run_tests.sh", "--dry-run", "-j", "1", "server-unit"],
                cwd=repo,
                text=True,
                capture_output=True,
                timeout=15,
            )

        self.assertEqual(result.returncode, 0, result.stderr)
        commands = [line for line in result.stderr.splitlines() if "dart test " in line]
        self.assertEqual(len(commands), 1, result.stderr)
        self.assertIn(unit_test, commands[0])
        self.assertNotIn("bad array subscript", result.stderr)


if __name__ == "__main__":
    unittest.main()
