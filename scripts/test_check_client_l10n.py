"""Exercise the localization check against a real Git index and worktree."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class CheckClientL10nTest(unittest.TestCase):
    def setUp(self):
        fixture = tempfile.TemporaryDirectory()
        self.addCleanup(fixture.cleanup)
        self.root = Path(fixture.name)
        self.client = self.root / "packages/client"
        self.client.mkdir(parents=True)
        self.catalog = self.client / "app_en.arb"
        self.catalog.write_text('{"label":"original"}\n', encoding="utf-8")
        (self.client / ".gitignore").write_text("/generated.dart\n", encoding="utf-8")
        self.git("init", "-q")
        self.git("add", "packages/client")
        scripts = self.root / "scripts"
        scripts.mkdir()
        self.check = scripts / "check-client-l10n.sh"
        shutil.copyfile(Path(__file__).with_name(self.check.name), self.check)
        flutter = self.root / "flutter"
        flutter.write_text(
            "#!/bin/sh\n"
            'test "$*" = gen-l10n && test -f app_en.arb || exit 99\n'
            'case "$TEST_GENERATOR" in\n'
            '  fail) exit 42 ;;\n'
            '  write) printf "%s\\n" "unexpected source rewrite" > app_en.arb ;;\n'
            'esac\n'
            'printf "%s\\n" "generated" > generated.dart\n',
            encoding="utf-8",
        )
        flutter.chmod(0o755)

    def git(self, *args):
        return subprocess.check_output(("git", *args), cwd=self.root)

    def run_check(self, generator="ok"):
        return subprocess.run(
            ("bash", self.check),
            cwd=self.root,
            env=dict(
                os.environ,
                PATH=f"{self.root}:{os.environ['PATH']}",
                TEST_GENERATOR=generator,
            ),
            capture_output=True,
            text=True,
        )

    def test_existing_patch_does_not_fail_generation(self):
        self.catalog.write_text('{"label":"staged"}\n', encoding="utf-8")
        self.git("add", "packages/client/app_en.arb")
        self.catalog.write_text('{"label":"unstaged"}\n', encoding="utf-8")
        staged, unstaged = self.git("diff", "--cached"), self.git("diff")
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.git("diff", "--cached"), staged)
        self.assertEqual(self.git("diff"), unstaged)
        self.assertEqual((self.client / "generated.dart").read_text(), "generated\n")

    def test_generator_rewrite_of_already_dirty_file_fails(self):
        self.catalog.write_text('{"label":"unstaged"}\n', encoding="utf-8")
        result = self.run_check("write")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("unexpected source rewrite", result.stdout)

    def test_generator_failure_is_propagated(self):
        result = self.run_check("fail")
        self.assertEqual(result.returncode, 42, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
