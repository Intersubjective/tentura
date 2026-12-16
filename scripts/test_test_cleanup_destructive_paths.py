"""Destructive paths of scripts/run_with_test_cleanup.sh: every removal it
makes stays inside what it owns. `rm` is intercepted (logged, never run), so
a regression here cannot delete anything while the test detects it."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parent.parent

# Logs its arguments (NUL after each, RS after each call); never removes
# anything.
LOGGING_RM = """#!/bin/bash
{ printf '%s\\0' "$@"; printf '\\036'; } >> "$RM_LOG"
"""
# 81% for the client build pressure check, the real df otherwise.
FAKE_DF = """#!/bin/bash
for arg in "$@"; do
  if [[ "$arg" == --output=pcent ]]; then printf 'Use%%\\n 81%%\\n'; exit 0; fi
done
exec /usr/bin/df "$@"
"""
FAKE_FINDMNT = "#!/bin/bash\nprintf 'tmpfs\\n'\n"


class Repo:
    def __init__(self, case):
        temporary = tempfile.TemporaryDirectory(prefix="tentura-cleanup-paths-")
        case.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        (self.root / "scripts").mkdir()
        shutil.copy2(ROOT / "scripts/run_with_test_cleanup.sh", self.root / "scripts")
        shutil.copytree(ROOT / "scripts/test_runner_shims", self.root / "scripts/test_runner_shims",
                        symlinks=True)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.tmp = self.root / "tmp"
        self.tmp.mkdir()
        self.rm_log = self.root / "rm.log"
        self.rm_log.write_text("")
        for name, text in (("rm", LOGGING_RM), ("df", FAKE_DF), ("findmnt", FAKE_FINDMNT)):
            path = self.bin / name
            path.write_text(text)
            path.chmod(0o755)
        self.env = {**os.environ, "PATH": f"{self.bin}:{os.environ['PATH']}",
                    "RM_LOG": str(self.rm_log), "TMPDIR": str(self.tmp),
                    "TENTURA_TEST_CLEANUP_SYSTEM_TMP": str(self.tmp), "SELFTEST_ISOLATED": "1",
                    "TENTURA_TEST_LOCK": "off"}
        for variable in ("TENTURA_TEST_CLEANUP_RUN", "TENTURA_TEST_LOCK_HELD", "TENTURA_TEST_LANE",
                         "TENTURA_TEST_TIMING_SWEEP"):
            self.env.pop(variable, None)

    def file(self, path, minutes_old):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text("x")
        stamp = time.time() - minutes_old * 60
        os.utime(target, (stamp, stamp))
        return target

    def wrapper(self, *arguments, timeout=60):
        return subprocess.run([str(self.root / "scripts/run_with_test_cleanup.sh"), *arguments],
                              cwd=self.root, env=self.env, text=True, capture_output=True,
                              timeout=timeout)

    def removals(self):
        """Every rm call, as its argument list."""
        calls = self.rm_log.read_text().split("\x1e")
        return [call.split("\0")[:-1] for call in calls if call]


class BuildCachePressureTest(unittest.TestCase):
    def test_pressure_cleanup_selects_only_the_test_caches(self):
        repo = Repo(self)
        build = "packages/client/build"
        caches = [repo.file(f"{build}/app.cache.dill.track.dill", 10),
                  repo.file(f"{build}/x/pack.dill", 10),
                  repo.file(f"{build}/test_cache/build/a.dill", 10),
                  # NUL-delimited: a newline in a name stays one exact path.
                  repo.file(f"{build}/test_cache/odd\nname.dill", 10)]
        kept = [repo.file(f"{build}/benchmark/results.json", 10),
                repo.file(f"{build}/native_assets/linux/libsqlite3.so", 10),
                repo.file(f"{build}/flutter_assets/AssetManifest.json", 10),
                repo.file(f"{build}/name with\nnewline.dill", 10),
                repo.file(f"{build}/fresh.cache.dill.track.dill", 1)]
        result = repo.wrapper("--no-lock", "--inactivity", "0", "--", "true")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("client build tmpfs 81% full", result.stderr)
        targets = {Path(arg) for call in repo.removals() for arg in call if not arg.startswith("-")}
        build_root = (repo.root / build).resolve()
        for target in targets:
            if build_root in target.parents:
                self.assertTrue(target.is_absolute(), target)
        for path in kept:
            self.assertNotIn(path.resolve(), targets, "not a test cache: must never be selected")
        self.assertNotIn(build_root, targets)
        for path in caches:
            self.assertIn(path.resolve(), targets, "old test caches are the ones to remove")


    def sweep(self, repo):
        result = repo.wrapper("--no-lock", "--inactivity", "0", "--", "true")
        self.assertEqual(result.returncode, 0, result.stderr)
        return result, [arg for call in repo.removals() for arg in call]

    def test_a_symlinked_build_root_is_not_swept(self):
        repo = Repo(self)
        outside = [repo.file("outside/test_cache/a.dill", 10),
                   repo.file("outside/app.cache.dill.track.dill", 10),
                   repo.file("outside/x/pack.dill", 10)]
        (repo.root / "packages/client").mkdir(parents=True)
        (repo.root / "packages/client/build").symlink_to("../../outside")
        result, removed = self.sweep(repo)
        self.assertEqual(removed, [], "a symlinked build root redirects nothing")
        self.assertIn("is a symlink", result.stderr)
        for path in outside:
            self.assertTrue(path.exists())

    def test_symlinked_caches_inside_the_build_are_not_followed(self):
        repo = Repo(self)
        build = repo.root / "packages/client/build"
        repo.file("packages/client/build/real.cache.dill.track.dill", 10)
        repo.file("outside/tc/a.dill", 10)
        repo.file("outside/pack.dill", 10)
        repo.file("outside/kernels/b.cache.dill.track.dill", 10)
        (build / "test_cache").symlink_to("../../../outside/tc")
        (build / "x").mkdir()
        (build / "x/pack.dill").symlink_to("../../../../outside/pack.dill")
        (build / "kernels").symlink_to("../../../outside/kernels")
        _, removed = self.sweep(repo)
        # The sweep runs before and after the command; the logging rm keeps files.
        self.assertEqual({arg for arg in removed if not arg.startswith("-")},
                         {str(build / "real.cache.dill.track.dill")})

    def test_a_name_ending_in_a_newline_is_removed_exactly(self):
        repo = Repo(self)
        build = repo.root / "packages/client/build"
        old = repo.file("packages/client/build/test_cache/foo\n", 10)
        repo.file("packages/client/build/test_cache/foo", 1)  # fresh: kept
        _, removed = self.sweep(repo)
        self.assertEqual({arg for arg in removed if not arg.startswith("-")}, {str(old)})
        self.assertTrue(str(build / "test_cache/foo") not in removed)


class RelativeTmpdirTest(unittest.TestCase):
    def test_a_relative_tmpdir_gives_only_absolute_removal_targets(self):
        repo = Repo(self)
        repo.env["TMPDIR"] = "tmp"
        repo.env["TENTURA_TEST_CLEANUP_SYSTEM_TMP"] = str(repo.tmp)
        run_id = "fedcba9876543210fedcba9876543210"
        # A stale marker (no live pid): every run reclaims it with rm -rf.
        stale = repo.tmp / "tentura-test-cleanup" / "0123456789abcdef0123456789abcdef"
        for arguments in (("--no-lock", "--inactivity", "0", "--", "true"),
                          ("--reaper", "--run-id", run_id, "--deadline", "0")):
            with self.subTest(arguments=arguments):
                repo.rm_log.write_text("")
                stale.mkdir(parents=True, exist_ok=True)
                result = repo.wrapper(*arguments)
                self.assertEqual(result.returncode, 0, result.stderr)
                operands = [arg for call in repo.removals() for arg in call
                            if arg not in ("-f", "-rf", "-r", "--")]
                self.assertTrue(operands, "expected some cleanup")
                for operand in operands:
                    self.assertTrue(operand.startswith("/"), f"relative removal target {operand!r}")
        self.assertIn(["-rf", str(repo.tmp / "tentura-test-cleanup" / run_id)], repo.removals())


class ReaperRunIdTest(unittest.TestCase):
    def test_a_missing_or_malformed_run_id_removes_nothing(self):
        for arguments in ((), ("--run-id", ""), ("--run-id", ".."), ("--run-id", "../x"),
                          ("--run-id", "a/b")):
            with self.subTest(arguments=arguments):
                repo = Repo(self)
                state = repo.tmp / "tentura-test-cleanup"
                # Another live run: the reaper's sweep must leave it alone.
                other = state / "0123456789abcdef0123456789abcdef"
                other.mkdir(parents=True)
                (other / "wrapper.pid").write_text(str(os.getpid()))
                result = repo.wrapper("--reaper", *arguments, "--deadline", "0", timeout=30)
                self.assertEqual(result.returncode, 0, result.stderr)
                for call in repo.removals():
                    for arg in call:
                        if arg.startswith("-"):
                            continue
                        target = Path(arg).resolve()
                        self.assertNotIn(target, {state.resolve(), repo.tmp.resolve()},
                                         f"reaper removal of a shared directory: {call}")
                        self.assertNotEqual(target.parent, state.parent,
                                            f"reaper removal outside its marker: {call}")
                self.assertFalse((state / "reaper.pid").exists(),
                                 "the reaper wrote into the state directory itself")

    def test_a_valid_run_id_reaps_its_own_marker(self):
        repo = Repo(self)
        state = repo.tmp / "tentura-test-cleanup"
        other = state / "0123456789abcdef0123456789abcdef"
        other.mkdir(parents=True)
        (other / "wrapper.pid").write_text(str(os.getpid()))
        run_id = "fedcba9876543210fedcba9876543210"
        result = repo.wrapper("--reaper", "--run-id", run_id, "--deadline", "0", timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(["-rf", str(state / run_id)], repo.removals())


if __name__ == "__main__":
    unittest.main()
