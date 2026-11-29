"""Server unit test discovery through the public test runner."""

from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


class ServerUnitDiscoveryTest(unittest.TestCase):
    def test_schedules_unit_tests_in_a_checkout_with_only_untagged_tests(self):
        with tempfile.TemporaryDirectory(prefix="tentura-server-unit-") as temporary:
            repo = Path(temporary)
            scripts = repo / "scripts"
            scripts.mkdir()
            for name in ("run_tests.sh", "ci_select_tests.py"):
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
