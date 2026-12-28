"""Use the real runner with small suite commands and a controlled memory reading."""

import re
import subprocess
import unittest

from lane_test_fixture import LaneTestRepo, RUNNER


class RunTestsLaneSchedulingTest(unittest.TestCase):
    def setUp(self):
        self.repo = LaneTestRepo(self)

    def test_overlap_permissions_are_declared_as_profile_pairs(self):
        script = self.repo.root / RUNNER
        source = script.read_text()
        tables = re.finditer(
            r"(?m)^[ \t]*(?:declare|typeset)[ \t]+-[aA][ \t]+"
            r"[A-Za-z_][A-Za-z_0-9]*=\(([^)]*)\)",
            source,
        )
        table = next(
            (table for table in tables if any(
                "server-mr" in line.split("#", 1)[0] and "client-all" in line.split("#", 1)[0]
                for line in table[1].splitlines()
            )),
            None,
        )
        self.assertIsNotNone(
            table,
            "The runner must declare a table entry authorizing the MeritRank and client pair.",
        )
        entries = table[1].splitlines(keepends=True)
        self.assertFalse(any("client-all" in entry and "server-files" in entry for entry in entries))
        denied = "".join(entry for entry in entries if not (
            "server-mr" in entry.split("#", 1)[0] and "client-all" in entry.split("#", 1)[0]
        ))
        script.write_text(source[:table.start(1)] + denied + source[table.end(1):])
        self.assert_dry_run_stages(
            ["server-mr", "client-all"],
            [(1, False, ["server-mr"]), (2, False, ["client-all"])],
        )

    def assert_dry_run_stages(self, arguments, expected):
        run = self.repo.run("bash", RUNNER, "--dry-run", *arguments)
        self.assertEqual(run.returncode, 0, run.stderr)
        stages = []
        for line in (run.stdout + run.stderr).splitlines():
            marker = re.search(
                r"\bstage\s+(\d+)\s+(parallel|concurrent|serial|sequential)\s*:\s*(.*)$",
                line,
                re.I,
            )
            if marker:
                number, mode, profiles = marker.groups()
                stages.append((
                    int(number),
                    mode.lower() in {"parallel", "concurrent"},
                    re.findall(r"(?:server|client)-[\w-]+", profiles),
                ))
        self.assertEqual(stages, expected, run.stderr)
        self.assertIn("flutter test ", run.stderr)
        self.assertIn("dart test ", run.stderr)
        self.assertFalse(list(self.repo.root.glob("*.start")), "A dry run launched a suite.")

    def test_dry_run_displays_a_concurrent_stage_for_an_allowed_pair(self):
        self.assert_dry_run_stages(
            ["server-mr", "client-all"],
            [(1, True, ["server-mr", "client-all"])],
        )

    def test_dry_run_displays_sequential_stages_for_an_unlisted_pair(self):
        self.assert_dry_run_stages(
            ["client-all", "server-files", "test/pg_test.dart"],
            [(1, False, ["client-all"]), (2, False, ["server-files"])],
        )

    def test_meritrank_and_client_start_together(self):
        self.repo.hold("mr")
        gate, log = self.repo.start("gate", "bash", RUNNER, "server-mr", "client-all")
        try:
            for suite in ("mr", "client"):
                self.repo.wait_for(self.repo.event(suite, "start").is_file,
                                   reason=f"The paired {suite} suite did not start.")
            self.assertFalse(self.repo.event("mr", "end").exists(), log.read_text())
        finally:
            self.repo.release("mr")
        self.assertEqual(gate.wait(timeout=12), 0, log.read_text())
        self.assertLess(
            int(self.repo.event("client", "start").read_text()),
            int(self.repo.event("mr", "end").read_text()),
        )

    def test_an_unlisted_pair_finishes_the_first_suite_before_the_second_starts(self):
        self.repo.hold("client")
        gate, log = self.repo.start(
            "gate", "bash", RUNNER, "client-all", "server-files", "test/pg_test.dart",
        )
        try:
            self.repo.wait_for(self.repo.event("client", "start").is_file,
                               reason="The first suite did not start.")
            with self.assertRaises(subprocess.TimeoutExpired):
                gate.wait(timeout=1)
            self.assertFalse(self.repo.event("pg-files", "start").exists(), log.read_text())
        finally:
            self.repo.release("client")
        self.assertEqual(gate.wait(timeout=12), 0, log.read_text())
        second = self.repo.event("pg-files", "start")
        self.assertTrue(second.is_file(), f"The second suite never ran:\n{log.read_text()}")
        self.assertGreaterEqual(
            int(second.read_text()), int(self.repo.event("client", "end").read_text())
        )


class RunTestsLaneConcurrencyTest(unittest.TestCase):
    def setUp(self):
        self.repo = LaneTestRepo(self)
        self.repo.write_command(
            "awk",
            '#!/bin/bash\n'
            'if [[ "${!#}" == /proc/meminfo ]]; then\n'
            '  set -- "${@:1:$#-1}" "$LANE_TEST_FIXTURES/meminfo"\n'
            'fi\n'
            'exec /usr/bin/awk "$@"\n',
        )

        # Run the real profile command against an isolated proc/cgroup view.
        self.cgroupfs = self.repo.root / "cgroup"
        membership = self.repo.root / "membership"
        membership.write_text("0::/runner.slice/gate.service\n")
        (self.cgroupfs / "runner.slice/gate.service").mkdir(parents=True)
        runner = self.repo.root / RUNNER
        runner.write_text(runner.read_text()
                          .replace("/proc/self/cgroup", str(membership))
                          .replace("/sys/fs/cgroup", str(self.cgroupfs)))

    def set_cgroup_memory(self, group, *, usage, high="max", limit="max"):
        directory = self.cgroupfs / group
        for name, mib in (("current", usage), ("high", high), ("max", limit)):
            value = mib * 1024 * 1024 if isinstance(mib, int) else mib
            (directory / f"memory.{name}").write_text(f"{value}\n")

    def test_paired_client_budget_respects_a_parent_cgroup_memory_high(self):
        self.set_available_memory(40_000)
        self.set_cgroup_memory("runner.slice/gate.service", usage=7000)
        self.set_cgroup_memory("runner.slice", usage=17_500, high=22_528, limit=28_672)
        result = self.repo.run("bash", RUNNER, "--dry-run", "server-mr", "client-all")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("stage 1 concurrent: server-mr client-all", result.stderr)
        self.assertIn("dart test -j 1 ", result.stderr)
        self.assertIn("flutter test -j 3 ", result.stderr)
        self.assert_memory_and_jobs_reported(result.stderr, 40_000, 3)

    def test_smallest_cgroup_headroom_wins_and_keeps_one_job(self):
        self.set_available_memory(40_000)
        self.set_cgroup_memory("runner.slice/gate.service", usage=1000, high=9000)
        self.set_cgroup_memory("runner.slice", usage=7000, limit=7000)
        result = self.repo.run("bash", RUNNER, "--dry-run", "client-all")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("flutter test -j 1 ", result.stderr)

    @staticmethod
    def meminfo(mib):
        return f"MemAvailable: {mib * 1024} kB\n"

    def set_available_memory(self, mib):
        (self.repo.root / "meminfo").write_text(self.meminfo(mib))

    def assert_memory_and_jobs_reported(self, transcript, mib, jobs):
        observations = [
            line for line in transcript.splitlines()
            if re.search(rf"\bMemAvailable\b.*(?<!\d)(?:{mib}|{mib * 1024})(?!\d)", line)
            and re.search(rf"\b(?:j=[ ]*{jobs}|jobs[=: ]+{jobs})\b|(?:^|\s)-j\s+{jobs}\b", line)
        ]
        self.assertEqual(len(observations), 1, transcript)

    def test_memory_sets_the_job_count_between_one_and_the_profile_cap(self):
        for mib, jobs in ((500, 1), (6500, 4), (30_000, 8)):
            with self.subTest(mib=mib):
                self.set_available_memory(mib)
                result = self.repo.run("bash", RUNNER, "--dry-run", "client-all")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(f"flutter test -j {jobs} ", result.stderr)
                self.assert_memory_and_jobs_reported(result.stderr, mib, jobs)

    def test_forced_jobs_are_reported_and_meritrank_stays_serial(self):
        self.set_available_memory(500)
        for profile, jobs in (
            ("server-unit", 3), ("server-mr", 1),
        ):
            with self.subTest(profile=profile):
                result = self.repo.run("bash", RUNNER, "--dry-run", "-j", "3", profile)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(f"dart test -j {jobs} ", result.stderr)
                self.assert_memory_and_jobs_reported(result.stderr, 500, jobs)

    def test_paired_lanes_report_each_memory_reading_and_job_count(self):
        self.set_available_memory(15_000)
        result = self.repo.run("bash", RUNNER, "--dry-run", "server-mr", "client-all")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("dart test -j 1 ", result.stderr)
        self.assertIn("flutter test -j 8 ", result.stderr)
        self.assert_memory_and_jobs_reported(result.stderr, 15_000, 1)
        self.assert_memory_and_jobs_reported(result.stderr, 15_000, 8)

    def test_each_suite_reads_memory_when_its_stage_starts(self):
        self.set_available_memory(2500)
        result = self.repo.run(
            "bash", RUNNER, "client-all", "server-files", "test/pg_test.dart",
            env={"LANE_TEST_MEM_AFTER_CLIENT": self.meminfo(9500)},
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("flutter test -j 1 ", result.stderr)
        # 9500 MiB / 1500 MiB per suite = 6 jobs, under the server-files cap of 8.
        self.assertIn("dart test -j 6 ", result.stderr)
        self.assert_memory_and_jobs_reported(result.stderr, 2500, 1)
        self.assert_memory_and_jobs_reported(result.stderr, 9500, 6)


if __name__ == "__main__":
    unittest.main()
