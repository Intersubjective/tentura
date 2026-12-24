"""Exercise the real cleanup wrapper and its resource locks with tiny suites."""

from pathlib import Path
import subprocess
import unittest

if __package__:
    from .lane_test_fixture import CLEANUP_FIXTURE, LaneTestRepo, RUNNER, WRAPPER
else:
    from lane_test_fixture import CLEANUP_FIXTURE, LaneTestRepo, RUNNER, WRAPPER


class TestCleanupLanes(unittest.TestCase):
    def setUp(self):
        self.repo = LaneTestRepo(self)

    def start_meritrank_holder(self):
        self.repo.hold("mr")
        holder, log = self.repo.start("holder", "bash", RUNNER, "server-mr")
        self.repo.wait_for(self.repo.event("mr", "start").is_file,
                           reason="The MeritRank command did not start.")
        return holder, log

    def test_cpu_profiles_start_while_meritrank_holds_its_lock(self):
        for profile, paths, suite in (
            ("server-unit", [], "unit"),
            ("client-all", [], "client"),
            ("client-files", ["test/widget_test.dart"], "client"),
        ):
            with self.subTest(profile=profile):
                repo = LaneTestRepo(self)
                self.repo = repo
                holder, holder_log = self.start_meritrank_holder()
                try:
                    worker, log = repo.start(profile, "bash", RUNNER, profile, *paths)
                    repo.wait_for(
                        repo.event(suite, "start").is_file,
                        reason=f"{profile} did not start while the shared lock was held.",
                    )
                    code = worker.wait(timeout=12)
                    self.assertEqual(code, 0, log.read_text())
                    self.assertIsNone(holder.poll(), holder_log.read_text())
                    self.assertNotRegex(
                        log.read_text(), r"(?im)(?:queue|wait).*\b(?:mr|meritrank|shared.instance)\b"
                    )
                finally:
                    repo.release("mr")

    def assert_waits_for_meritrank(self, suite, *command, cwd=None, env=None):
        holder, holder_log = self.start_meritrank_holder()
        worker, log = self.repo.start(suite, *command, cwd=cwd, env=env)
        try:
            self.repo.wait_for_shared_lock_queue(log)
            self.assertFalse(self.repo.event(suite, "start").exists(), log.read_text())
            self.assertIsNone(holder.poll(), holder_log.read_text())
        finally:
            self.repo.release("mr")
        self.assertEqual(holder.wait(timeout=6), 0, holder_log.read_text())
        self.assertEqual(worker.wait(timeout=10), 0, log.read_text())
        self.assertGreaterEqual(
            int(self.repo.event(suite, "start").read_text()),
            int(self.repo.event("mr", "end").read_text()),
        )

    def test_postgres_waits_for_the_meritrank_holder_to_exit(self):
        # Select only the normal pg file in this fixture. RSS has its own check.
        (self.repo.root / "packages/server/test/rss_test.dart").unlink()
        self.assert_waits_for_meritrank("pg", "bash", RUNNER, "server-pg")

    def test_multi_connection_perf_load_and_rss_runs_use_the_shared_lock(self):
        for tag in ("multi-connection", "perf", "load", "rss"):
            with self.subTest(tag=tag):
                self.repo = LaneTestRepo(self)
                if tag == "rss":
                    self.assert_waits_for_meritrank(
                        tag, "bash", RUNNER, "server-files", "test/rss_test.dart",
                    )
                else:
                    self.assert_waits_for_meritrank(
                        tag, "bash", str(self.repo.root / WRAPPER), "--timeout", "8s",
                        "--", "dart", "test", "--tags", tag, "--exclude-tags", "mr", "-j", "1",
                        cwd=self.repo.root / "packages/server",
                    )

    def test_multi_connection_run_over_a_directory_compiles_only_tagged_files(self):
        server = self.repo.root / "packages/server"
        (server / "test/nested").mkdir()
        (server / "test/nested/other_multi_test.dart").write_text(
            "@Tags(['pg', 'multi-connection'])\nlibrary;\n"
        )
        (server / "test/nested/plain_test.dart").write_text("library;\n")
        argv = self.repo.root / "dart-argv"
        self.repo.write_command(
            "dart", f'#!/bin/sh\nprintf "%s\\n" "$@" > {argv}\n'
        )
        for paths, expected in (
            (["test/nested"], ["test/nested/other_multi_test.dart"]),
            (["test"], ["test/multi_test.dart", "test/nested/other_multi_test.dart"]),
            ([], ["test/multi_test.dart", "test/nested/other_multi_test.dart"]),
        ):
            with self.subTest(paths=paths):
                worker, log = self.repo.start(
                    "multi-select", "bash", str(self.repo.root / WRAPPER),
                    "--timeout", "8s", "--", "dart", "test", "--tags",
                    "multi-connection", "--exclude-tags", "mr", "-j", "1", *paths,
                    cwd=server,
                )
                self.assertEqual(worker.wait(timeout=12), 0, log.read_text())
                files = [a for a in argv.read_text().split() if a.endswith(".dart")]
                self.assertEqual(sorted(files), expected)

    def test_scoped_multi_connection_run_selects_files_independent_of_flag_order(self):
        server = self.repo.root / "packages/server"
        agent = server / "test/agent"
        agent.mkdir()
        (agent / "concurrent_test.dart").write_text(
            "@Tags(['pg', 'multi-connection'])\nlibrary;\n"
        )
        (agent / "ordinary_test.dart").write_text("@Tags(['pg'])\nlibrary;\n")
        argv = self.repo.root / "dart-argv"
        self.repo.write_command(
            "dart", '#!/bin/sh\nprintf "%s\\n" "$@" > "$LANE_TEST_FIXTURES/dart-argv"\n'
        )

        worker, log = self.repo.start(
            "scoped-multi-select", "bash", str(self.repo.root / WRAPPER),
            "--no-lock", "--timeout", "8s", "--", "dart", "test",
            "-j", "1", "--tags", "multi-connection", "--exclude-tags", "mr",
            "test/agent", cwd=server,
        )

        self.assertEqual(worker.wait(timeout=12), 0, log.read_text())
        args = argv.read_text().splitlines()
        self.assertEqual(args[0], "test")
        self.assertEqual(args[args.index("-j") + 1], "1")
        self.assertEqual(args[args.index("--tags") + 1], "multi-connection")
        self.assertIn("mr", args[args.index("--exclude-tags") + 1].split(" || "))
        # Exclude both untagged suites in the directory and tagged suites outside it.
        self.assertEqual(
            [arg for arg in args if arg.startswith("test/")],
            ["test/agent/concurrent_test.dart"],
            f"Dart received these arguments: {args}",
        )

    def test_ci_pool_one_pg_step_compiles_tagged_files_in_batches(self):
        # CI's step-1 command, verbatim: one compiler for the whole pg
        # inventory keeps every kernel and fills a RAM-backed TMPDIR.
        server = self.repo.root / "packages/server"
        calls = self.repo.root / "dart-calls"
        self.repo.write_command(
            "dart",
            "#!/bin/sh\n"
            f'{{ echo "pool=$TENTURA_TEST_PG_POOL_SIZE"; printf "%s\\n" "$@"; '
            f"echo ---; }} >> {calls}\n",
        )
        worker, log = self.repo.start(
            "pool-one", "bash", str(self.repo.root / WRAPPER), "--timeout", "8s",
            "--", "env", "TENTURA_TEST_PG_POOL_SIZE=1", "dart", "test",
            "--tags", "pg", "--exclude-tags", "mr,multi-connection",
            cwd=server, env={"TENTURA_TEST_CHUNK": "2"},
        )
        self.assertEqual(worker.wait(timeout=12), 0, log.read_text())
        batches = [b.split() for b in calls.read_text().split("---") if b.strip()]
        self.assertEqual(len(batches), 2, log.read_text())
        for batch in batches:
            self.assertEqual(batch[0], "pool=1")
            self.assertIn("--tags", batch)
            self.assertEqual(batch[batch.index("--tags") + 1], "pg")
        files = [a for b in batches for a in b if a.endswith(".dart")]
        self.assertEqual(sorted(files), [
            "test/mr_test.dart", "test/multi_test.dart",
            "test/pg_test.dart", "test/rss_test.dart",
        ])

    def test_cleanup_reaps_only_orphans_from_its_own_lane(self):
        executable = self.repo.root / "process-fixture"
        subprocess.run(["cc", "-O2", "-Wall", "-Wextra", "-Werror",
                        str(CLEANUP_FIXTURE), "-o", str(executable)],
                       capture_output=True, text=True, timeout=10, check=True)
        lanes = {}
        for lane in ("shared-instance", "cpu"):
            result = self.repo.run(
                "bash", WRAPPER, "--timeout", "6s", "--", "bash", "-c",
                'printf "%s\\n%s\\n" "$TMPDIR" "$TENTURA_TEST_CLEANUP_RUN"',
                env={"TENTURA_TEST_LANE": lane},
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            tmpdir, run_id = result.stdout.splitlines()
            marker = Path(tmpdir) / "tentura-test-cleanup" / run_id
            self.repo.wait_for(lambda: not marker.exists(),
                               reason=f"The {lane} probe reaper did not finish.")
            lanes[lane] = (tmpdir, run_id, marker)

        sleepers = {}
        for lane, (tmpdir, run_id, marker) in lanes.items():
            ready = self.repo.root / f"{lane}.pid"
            sleeper = subprocess.Popen(
                [str(executable), "--standin-compiler", str(ready)],
                env={**self.repo.env, "TMPDIR": tmpdir, "TENTURA_TEST_LANE": lane,
                     "TENTURA_TEST_CLEANUP_RUN": run_id},
                start_new_session=True,
            )
            self.addCleanup(self.stop_sleeper, sleeper)
            self.repo.wait_for(ready.is_file, reason=f"The {lane} sleeper did not start.")
            (self.repo.root / "proc" / str(sleeper.pid)).symlink_to(f"/proc/{sleeper.pid}")
            marker.mkdir(parents=True, exist_ok=True)
            # CPU marker represents an abandoned launcher. The other lane's
            # marker still has an owner while the cleanup probe runs.
            pid = str(sleeper.pid) if lane == "shared-instance" else "2147483647"
            (marker / "wrapper.pid").write_text(f"{pid}\n")
            sleepers[lane] = sleeper

        for lane, sleeper in sleepers.items():
            self.assertIsNone(sleeper.poll(), f"The {lane} sleeper must start alive.")
            tag = f"TENTURA_TEST_CLEANUP_RUN={lanes[lane][1]}".encode()
            self.assertIn(tag, Path(f"/proc/{sleeper.pid}/environ").read_bytes().split(b"\0"))

        live, stale = sleepers["shared-instance"], sleepers["cpu"]
        # A concurrent unscoped sweep must leave the fixture processes alone.
        unscoped = self.repo.run("bash", WRAPPER, "--sweep-only")
        self.assertEqual(unscoped.returncode, 0, unscoped.stderr)
        self.assertIsNone(live.poll(), unscoped.stderr)
        self.assertIsNone(stale.poll(), unscoped.stderr)

        # Advertise compiler argv only inside the CPU sweep's fixture view.
        # Keep the PIDs, environments, lane markers and signals real.
        fixture_path = self.repo.root / "bin"
        (fixture_path / "sitecustomize.py").write_text(f"""
from pathlib import Path

read_bytes = Path.read_bytes
compiler_paths = ("/proc/{live.pid}/cmdline", "/proc/{stale.pid}/cmdline")

def read_fixture_proc(path):
    argv = read_bytes(path)
    if str(path) in compiler_paths:
        return b"frontend_server_aot.dart.snapshot\\0" + argv
    return argv

Path.read_bytes = read_fixture_proc
""")
        status = self.repo.run(
            "bash", WRAPPER, "--timeout", "6s", "--", "bash", "-c",
            'printf "%s\\n%s\\n" "$TMPDIR" "$TENTURA_TEST_CLEANUP_RUN"\n'
            'awk \'{print $3}\' "/proc/$1/stat" 2>/dev/null || echo gone',
            "stat-probe", str(live.pid),
            env={"TENTURA_TEST_LANE": "cpu", "PYTHONPATH": str(fixture_path)},
        )
        self.assertEqual(status.returncode, 0, status.stderr)
        tmpdir, run_id, live_at_start = status.stdout.splitlines()
        marker = Path(tmpdir) / "tentura-test-cleanup" / run_id
        self.repo.wait_for(lambda: not marker.exists(),
                           reason="The CPU wrapper's exit reaper did not finish.")
        self.assertNotIn(live_at_start, ("Z", "gone"), status.stderr)
        self.assertIsNone(live.poll(), status.stderr)
        self.assertIsNotNone(stale.poll(), status.stderr)

    def test_sweep_preserves_kernels_owned_outside_its_pid_view(self):
        self.repo.hold("client")
        owner, owner_log = self.repo.start(
            "kernel-owner", "bash", WRAPPER, "--no-lock", "--timeout", "15s",
            "--", "flutter", "test",
        )
        self.repo.wait_for(self.repo.event("client", "start").is_file,
                           reason="The wrapped test owner did not start.")
        shared = self.repo.root / "tmp"
        private = self.repo.root / "private"
        private.mkdir()
        kernel = shared / "dart_test.kernel.in-use"
        kernel.mkdir()
        output = kernel / "test.dart_26.dill"
        output.write_bytes(b"compiled kernel")
        abandoned = private / "dart_test.kernel.abandoned"
        abandoned.mkdir()

        sweep_env = {"TMPDIR": str(private),
                     "TENTURA_TEST_CLEANUP_SYSTEM_TMP": str(shared)}
        try:
            sweep = self.repo.run("bash", WRAPPER, "--no-lock", "--sweep-only",
                                  env=sweep_env, timeout=6)
            self.assertEqual(sweep.returncode, 0, sweep.stderr)
            self.assertIsNone(owner.poll(), owner_log.read_text())
            self.assertFalse(abandoned.exists(), sweep.stderr)
            self.assertTrue(output.exists(), sweep.stderr)
            self.assertEqual(output.read_bytes(), b"compiled kernel")
        finally:
            self.repo.release("client")

        self.assertEqual(owner.wait(timeout=6), 0, owner_log.read_text())
        self.repo.wait_for(lambda: not kernel.exists(),
                           reason="The finished run's kernel was not collected.")

    def test_default_dart_run_keeps_its_kernel_outside_the_flat_sweep(self):
        runtime = self.repo.root / "tmp"
        self.assert_dart_kernel_survives_flat_sweep(
            runtime / "tentura-test-tmp",
            prefix=("env", "-u", "TMPDIR", "-u", "CI"),
            env={"XDG_RUNTIME_DIR": str(runtime), "TENTURA_TEST_TMP_MIN_MB": "1"},
        )

    def test_explicit_dart_tmpdir_keeps_its_kernel_outside_the_flat_sweep(self):
        self.assert_dart_kernel_survives_flat_sweep(self.repo.root / "tmp")

    def assert_dart_kernel_survives_flat_sweep(self, shared, *, prefix=(), env=None):
        ready = self.repo.root / "kernel.ready"
        self.repo.write_command("stat", "#!/bin/sh\nprintf 'tmpfs\\n'\n")
        self.repo.write_command("dart", """#!/bin/sh
set -eu
kernel="$TMPDIR/dart_test.kernel.repro"
mkdir "$kernel"
printf 'compiled kernel' >"$kernel/test.dart_4.dill"
printf 'All tests passed!\\n'
printf '%s' "$TMPDIR" >"$LANE_TEST_FIXTURES/kernel.ready"
while [ ! -e "$LANE_TEST_FIXTURES/unit.release" ]; do sleep 0.05; done
cp "$kernel/test.dart_4.dill" "$LANE_TEST_FIXTURES/cached.dill"
""")
        owner, log = self.repo.start(
            "private-dart", *prefix, "bash", WRAPPER,
            "--timeout", "8s", "--", "dart", "test",
            env=env,
        )
        self.repo.wait_for(ready.is_file, reason="The compiler fixture did not start.")
        workspace = Path(ready.read_text())
        kernel = workspace / "dart_test.kernel.repro"
        self.assertTrue((kernel / "test.dart_4.dill").is_file())
        # Older checkouts sweep flat kernel directories without taking the lease.
        flat_kernel = shared / kernel.name
        if flat_kernel.exists():
            (flat_kernel / "test.dart_4.dill").unlink()
            flat_kernel.rmdir()
        abandoned = shared / ".dart-test-runs" / "tentura-dart-test.abandoned"
        (abandoned / "dart_test.kernel.abandoned").mkdir(parents=True)
        sweep = self.repo.run(
            "bash", WRAPPER, "--no-lock", "--sweep-only",
            env={"TMPDIR": str(shared), "NESTED_TMP_MIN_AGE_MIN": "0"},
            timeout=6,
        )
        self.assertEqual(sweep.returncode, 0, sweep.stderr)
        self.assertFalse(abandoned.exists(), sweep.stderr)
        kernel_survived = (kernel / "test.dart_4.dill").is_file()
        (self.repo.root / "unit.release").touch()
        self.assertEqual(owner.wait(timeout=8), 0, log.read_text())
        self.assertTrue(kernel_survived, sweep.stderr)
        self.assertEqual((self.repo.root / "cached.dill").read_bytes(), b"compiled kernel")
        self.repo.wait_for(lambda: not workspace.exists(),
                           reason="The Dart workspace was not reclaimed.")

    @staticmethod
    def stop_sleeper(process):
        if process.poll() is None:
            process.kill()
        process.wait(timeout=3)


if __name__ == "__main__":
    unittest.main()
