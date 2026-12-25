"""run_tests.sh green cache: a whole profile that passed on this exact tree is
not run again; any change to the tree, a failure, RUN_TESTS_FRESH=1 or an
expired stamp runs it.

Run with python3 scripts/test_run_tests_green_cache.py.
"""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
FAKE_WRAP = """#!/usr/bin/env bash
# Stands in for run_with_test_cleanup.sh: records the call, optionally
# writes a file, exits $FAKE_EXIT.
printf '%s\\n' "$*" >> "$FAKE_CALLS"
if [[ -n "${FAKE_WRITE:-}" ]]; then echo changed > "$FAKE_WRITE"; fi
exit "${FAKE_EXIT:-0}"
"""


class GreenCacheTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="tentura-green-")
        self.addCleanup(temporary.cleanup)
        self.tmp = Path(temporary.name)
        self.repo = self.tmp / "repo"
        scripts = self.repo / "scripts"
        scripts.mkdir(parents=True)
        for name in ("run_tests.sh", "test_tags.py", "affected_tests.py"):
            shutil.copy2(ROOT / "scripts" / name, scripts / name)
        (scripts / "run_with_test_cleanup.sh").write_text(FAKE_WRAP)
        (scripts / "run_with_test_cleanup.sh").chmod(0o755)
        for name in ("check_skwasm_single_thread.sh", "check_flutter_semantics_patch.sh"):
            (scripts / name).write_text("exit 0\n")
        (self.repo / "packages/client/lib").mkdir(parents=True)
        (self.repo / "packages/client/lib/a.dart").write_text("class A {}\n")
        (self.repo / ".gitignore").write_text("ignored.txt\n")
        self.calls = self.tmp / "calls.log"
        self.git("init", "-q")
        self.git("add", "-A")
        self.git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "seed")

    def git(self, *args):
        subprocess.run(["git", *args], cwd=self.repo, check=True, capture_output=True)

    def run_profile(self, *args, **env):
        self.calls.write_text("")
        result = subprocess.run(
            ["bash", "scripts/run_tests.sh", *args],
            cwd=self.repo, text=True, capture_output=True, timeout=60,
            env={**os.environ, "FAKE_CALLS": str(self.calls), "XDG_CACHE_HOME": str(self.tmp / "cache"),
                 "RUN_TESTS_FRESH": "", **env},
        )
        ran = bool(self.calls.read_text().strip())
        return result, ran

    def test_a_green_profile_is_not_run_again_on_the_same_tree(self):
        result, ran = self.run_profile("client-gates")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(ran)
        result, ran = self.run_profile("client-gates")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(ran, result.stderr)
        self.assertIn("passed on this exact tree", result.stderr)
        # ./scripts and scripts spell the same command; the stamp is per tree, not per string.
        result, ran = self.run_profile("-j", "2", "client-gates")
        self.assertFalse(ran)

    def test_any_change_to_the_tree_runs_it_again(self):
        self.run_profile("client-gates")
        (self.repo / "packages/client/lib/a.dart").write_text("class A { int x = 1; }\n")
        self.assertTrue(self.run_profile("client-gates")[1], "tracked edit")
        self.assertFalse(self.run_profile("client-gates")[1])
        (self.repo / "packages/client/lib/new.dart").write_text("class N {}\n")
        self.assertTrue(self.run_profile("client-gates")[1], "untracked file")
        self.git("add", "-A")
        self.assertFalse(self.run_profile("client-gates")[1], "staging alone changes nothing a check sees")
        self.git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "more")
        self.assertTrue(self.run_profile("client-gates")[1], "another HEAD")

    def test_ignored_files_do_not_invalidate(self):
        self.run_profile("client-gates")
        (self.repo / "ignored.txt").write_text("build output\n")
        self.assertFalse(self.run_profile("client-gates")[1])

    def test_a_failure_is_never_cached(self):
        result, ran = self.run_profile("client-gates", FAKE_EXIT="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(self.run_profile("client-gates")[1])

    def test_fresh_dry_run_and_expiry_run_it(self):
        self.run_profile("client-gates")
        self.assertTrue(self.run_profile("client-gates", RUN_TESTS_FRESH="1")[1])
        dry, _ = self.run_profile("--dry-run", "client-gates")
        self.assertIn("check-analysis.sh packages/client", dry.stderr, "dry-run prints, never skips")
        stamp = Path(subprocess.run(["git", "rev-parse", "--absolute-git-dir"], cwd=self.repo,
                                    capture_output=True, text=True).stdout.strip()) / "tentura-green-client-gates"
        head, tree, when, executed = stamp.read_text().split()
        stamp.write_text(f"{head} {tree} {int(when) - 3600} {executed}\n")
        self.assertFalse(self.run_profile("client-gates")[1], "within the default 240 min")
        self.assertTrue(self.run_profile("client-gates", RUN_TESTS_GREEN_TTL_MIN="30")[1], "older than the TTL")

    def test_a_profile_that_changes_the_tree_is_not_cached(self):
        self.run_profile("client-gates", FAKE_WRITE=str(self.repo / "packages/client/lib/gen.dart"))
        result, ran = self.run_profile("client-gates")
        self.assertTrue(ran)

    def test_stamps_are_per_profile_and_affected_profiles_are_untouched(self):
        self.run_profile("client-gates")
        self.assertTrue(self.run_profile("server-gates")[1])
        self.assertFalse(self.run_profile("server-gates")[1])
        stamps = sorted(p.name for p in (self.repo / ".git").glob("tentura-green-*"))
        self.assertEqual(stamps, ["tentura-green-client-gates", "tentura-green-server-gates"])


if __name__ == "__main__":
    unittest.main()
