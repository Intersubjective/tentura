"""Exercise the credentials codegen gate with a real Git worktree."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class CheckClientCredentialsCodegenTest(unittest.TestCase):
    def setUp(self):
        fixture = tempfile.TemporaryDirectory()
        self.addCleanup(fixture.cleanup)
        self.root = Path(fixture.name)
        self.client = self.root / "packages/client"
        gql = self.client / "lib/features/credentials/data/gql"
        gql.mkdir(parents=True)
        self.source = gql / "agent_grants.graphql"
        self.source.write_text("query Grants { id }\n", encoding="utf-8")
        (self.client / ".gitignore").write_text("_g/\n", encoding="utf-8")
        self.git("init", "-q")
        self.git("add", "packages/client")

        script = Path(__file__).with_name("check-client-credentials-codegen.sh")
        self.check = self.root / "scripts" / script.name
        self.check.parent.mkdir()
        shutil.copyfile(script, self.check)
        dart = self.root / "dart"
        dart.write_text(
            "#!/bin/sh\n"
            'source=lib/features/credentials/data/gql/agent_grants.graphql\n'
            'test "$#" = 4 && test "$*" = "run build_runner build -d" '
            '&& test -f "$source" || exit 99\n'
            'case "$TEST_GENERATOR" in\n'
            '  fail) exit 42 ;;\n'
            '  rewrite) printf "%s\\n" "unexpected source rewrite" > "$source" ;;\n'
            'esac\n'
            'mkdir "${source%/*}/_g" &&\n'
            'printf "%s\\n" generated > "${source%/*}/_g/agent_grants.req.gql.dart"\n',
            encoding="utf-8",
        )
        dart.chmod(0o755)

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

    def test_existing_patch_passes_and_is_preserved(self):
        self.source.write_text("query Grants { id title }\n", encoding="utf-8")
        self.git("add", str(self.source))
        self.source.write_text("query Grants { id title created_at }\n", encoding="utf-8")
        staged, unstaged = self.git("diff", "--cached"), self.git("diff")

        result = self.run_check()

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.git("diff", "--cached"), staged)
        self.assertEqual(self.git("diff"), unstaged)
        generated = self.source.parent / "_g" / "agent_grants.req.gql.dart"
        self.assertEqual(generated.read_text(encoding="utf-8"), "generated\n")

    def test_rewrite_of_already_dirty_file_fails(self):
        self.source.write_text("query Grants { id created_at }\n", encoding="utf-8")
        result = self.run_check("rewrite")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("unexpected source rewrite", result.stdout)

    def test_generator_failure_is_propagated(self):
        result = self.run_check("fail")
        self.assertEqual(result.returncode, 42, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
