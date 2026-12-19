#!/usr/bin/env python3
"""scripts/run_tests.sh prints one `ALLOY_EVIDENCE component=<profile>
executed=<n>` line per profile (per lane of a combined invocation) when it
finishes: n = tests the runners executed, summed over chunks, a gate retry not
counted again. Real runs against the fake dart/flutter of
test_run_tests_timing.py, which prints reporter progress lines."""

import re
import unittest

from test_run_tests_timing import Fixture

EVIDENCE = re.compile(r"(?m)^ALLOY_EVIDENCE component=(\S+) executed=(\d+)$")


def evidence(output):
    return [(component, int(count)) for component, count in EVIDENCE.findall(output)]


class EvidenceTest(unittest.TestCase):
    def test_a_single_profile_prints_one_line_with_its_count(self):
        rc, output, ran = Fixture(self).run("-j", "2", "server-unit")
        self.assertEqual(rc, 0, output)
        self.assertEqual(evidence(output), [("server-unit", len(ran))])
        self.assertGreater(len(ran), 0)

    def test_a_lane_that_selects_nothing_reports_zero_and_still_passes(self):
        rc, output, ran = Fixture(self).run("client-affected")
        self.assertEqual(rc, 0, output)
        self.assertEqual((evidence(output), ran), ([("client-affected", 0)], set()))

    def test_chunks_are_summed_into_one_line(self):
        rc, output, ran = Fixture(self).run("-j", "1", "server-mr", env={"TENTURA_TEST_CHUNK": "1"})
        self.assertEqual(rc, 0, output)
        self.assertGreaterEqual(output.count("[run-tests] dart test"), 2, output)
        self.assertEqual(evidence(output), [("server-mr", len(ran))])

    def test_a_combined_invocation_prints_one_line_per_lane_after_the_lane(self):
        fixture = Fixture(self, ["packages/client/test/a_test.dart"])
        rc, output, ran = fixture.run("server-mr", "client-affected", merged=True)
        self.assertEqual(rc, 0, output)
        self.assertEqual(sorted(evidence(output)), [("client-affected", 1), ("server-mr", 1)])
        lines = output.splitlines()
        for component, package in (("server-mr", "server/"), ("client-affected", "client/")):
            line = lines.index(f"ALLOY_EVIDENCE component={component} executed=1")
            last_test = max(i for i, text in enumerate(lines)
                            if re.match(r"^00:0\d \+\d", text) and package in text)
            self.assertGreater(line, last_test, output)

    def test_a_gate_retry_is_not_counted_twice(self):
        # The failing file is retried once (and fails again): 2 tests in it,
        # 1 in the other changed file, each counted once.
        changed = ["packages/server/test/mixed_timing_test.dart", "packages/server/test/unit_test.dart"]
        rc, output, ran = Fixture(self, changed).run(
            "-j", "2", "server-affected",
            env={"FAKE_FAIL": "server/test/unit_test.dart::a"})
        self.assertNotEqual(rc, 0, output)
        self.assertIn("retrying 1 failed test files", output)
        self.assertEqual(evidence(output), [("server-affected", 2)])

    def test_a_failing_profile_still_reports(self):
        rc, output, _ = Fixture(self).run("server-files", "test/unit_test.dart",
                                          env={"FAKE_FAIL": "server/test/unit_test.dart::a"})
        self.assertNotEqual(rc, 0, output)
        self.assertEqual(evidence(output), [("server-files", 1)])

    def test_a_dry_run_prints_no_evidence(self):
        rc, output, _ = Fixture(self).run("--dry-run", "server-unit")
        self.assertEqual((rc, evidence(output)), (0, []), output)


# --- evidence on the paths that run nothing because a stamp proves the tree green
# A whole-profile green stamp hit and the "nothing changed" path of the affected
# profiles both report the count the green run executed, marked `cached=stamp`.
# Real runs in a real git repo (stamps live in its git dir).

import subprocess
from pathlib import Path

CACHED = re.compile(r"(?m)^ALLOY_EVIDENCE component=(\S+) executed=(\d+) cached=stamp$")
ANY = re.compile(r"(?m)^ALLOY_EVIDENCE component=(\S+) executed=(\d+)( cached=\S+)?$")
CLIENT_TEST = "packages/client/test/a_test.dart"


class StampFixture(Fixture):
    """Fixture on a real git repo, green stamps enabled."""

    def __init__(self, case):
        super().__init__(case)
        # Fixture installs a fake bin/git, which would hide the repo this needs.
        (self.repo / "bin/git").unlink()
        # The gates call these scripts; stubs that pass and touch nothing.
        self.executable("scripts/check_cross_package_imports.py", "#!/usr/bin/env python3\n")
        for name in ("check-analysis.sh", "check_skwasm_single_thread.sh",
                     "check_flutter_semantics_patch.sh"):
            self.executable(f"scripts/{name}", "#!/bin/sh\nexit 0\n")
        # Keep the run log out of the tree: a tree that changes while a profile
        # runs is never stamped.
        self.log = self.repo.parent / (self.repo.name + "-ran.log")
        self.env["FAKE_LOG"] = str(self.log)
        self.env["RUN_TESTS_FRESH"] = ""
        self.git("init", "-q")
        self.git("add", "-A")
        self.git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "seed")

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=self.repo, check=True,
                              capture_output=True, text=True).stdout.strip()

    def stamp(self, name):
        return Path(self.git("rev-parse", "--absolute-git-dir")) / name

    def edit_client_test(self):
        path = self.repo / CLIENT_TEST
        path.write_text(path.read_text() + "\n// edited\n")


def counted(output):
    return [(c, int(n)) for c, n, _ in ANY.findall(output)]


TEST_PROFILES = ("server-unit", "client-all")
GATE_PROFILES = ("server-gates", "client-gates")


class EvidenceOnCachedPathsTest(unittest.TestCase):
    def test_a_green_stamp_hit_reports_the_count_of_the_green_run(self):
        for profile in TEST_PROFILES:
            with self.subTest(profile=profile):
                fixture = StampFixture(self)
                rc, output, ran = fixture.run("-j", "2", profile)
                self.assertEqual(rc, 0, output)
                executed = len(ran)
                self.assertGreater(executed, 0)

                rc, output, ran = fixture.run("-j", "2", profile)
                self.assertEqual(rc, 0, output)
                self.assertEqual(ran, set(), "a stamp hit runs nothing")
                self.assertEqual(CACHED.findall(output), [(profile, str(executed))], output)
                self.assertEqual(len(ANY.findall(output)), 1, output)

    def test_a_green_stamp_hit_of_a_gate_profile_reports_its_count(self):
        for profile in GATE_PROFILES:
            with self.subTest(profile=profile):
                fixture = StampFixture(self)
                rc, output, _ = fixture.run(profile)
                self.assertEqual(rc, 0, output)
                executed = counted(output)
                self.assertEqual([c for c, _ in executed], [profile], output)

                rc, output, _ = fixture.run(profile)
                self.assertEqual(rc, 0, output)
                self.assertEqual(CACHED.findall(output), [(profile, str(executed[0][1]))], output)
                self.assertEqual(len(ANY.findall(output)), 1, output)

    def test_requiring_evidence_does_not_stop_a_whole_profile_stamp_hit(self):
        for variable in ("RUN_TESTS_EVIDENCE", "ALLOY_GATE_BASE"):
            with self.subTest(variable=variable):
                fixture = StampFixture(self)
                rc, output, ran = fixture.run("-j", "2", "server-unit")
                self.assertEqual(rc, 0, output)
                executed = len(ran)
                value = "1" if variable == "RUN_TESTS_EVIDENCE" else fixture.git("rev-parse", "HEAD")

                rc, output, ran = fixture.run("-j", "2", "server-unit", env={variable: value})
                self.assertEqual(rc, 0, output)
                self.assertEqual(ran, set())
                self.assertEqual(CACHED.findall(output), [("server-unit", str(executed))], output)

    def test_the_green_stamp_stores_the_executed_count_as_a_fourth_field(self):
        for profile in TEST_PROFILES:
            with self.subTest(profile=profile):
                fixture = StampFixture(self)
                rc, output, ran = fixture.run("-j", "2", profile)
                self.assertEqual(rc, 0, output)
                fields = fixture.stamp(f"tentura-green-{profile}").read_text().split()
                self.assertEqual(len(fields), 4, fields)
                self.assertEqual(fields[3], str(len(ran)))

    def test_a_green_stamp_without_a_count_never_reports_a_wrong_count(self):
        fixture = StampFixture(self)
        rc, output, ran = fixture.run("-j", "2", "server-unit")
        self.assertEqual(rc, 0, output)
        executed = len(ran)
        stamp = fixture.stamp("tentura-green-server-unit")
        stamp.write_text(" ".join(stamp.read_text().split()[:3]) + "\n")

        rc, output, ran = fixture.run("-j", "2", "server-unit")
        self.assertEqual(rc, 0, output)
        self.assertEqual(counted(output), [("server-unit", executed)], output)
        if not CACHED.findall(output):
            self.assertEqual(len(ran), executed, "no cached marker: the count comes from a real run")

    def test_an_unchanged_tree_reports_the_count_the_affected_run_executed(self):
        fixture = StampFixture(self)
        fixture.edit_client_test()
        rc, output, ran = fixture.run("client-affected")
        self.assertEqual(rc, 0, output)
        executed = len(ran)
        self.assertGreater(executed, 0, "the edited test file must select itself")

        rc, output, ran = fixture.run("client-affected")
        self.assertEqual(rc, 0, output)
        self.assertEqual(ran, set())
        self.assertEqual(CACHED.findall(output), [("client-affected", str(executed))], output)
        self.assertEqual(len(ANY.findall(output)), 1, output)

    def test_the_affected_stamp_appends_the_executed_count_to_the_snapshot(self):
        fixture = StampFixture(self)
        fixture.edit_client_test()
        rc, output, ran = fixture.run("client-affected")
        self.assertEqual(rc, 0, output)
        fields = fixture.stamp("tentura-affected-green-packages-client").read_text().split()
        self.assertGreaterEqual(len(fields), 3, fields)
        self.assertEqual(fields[0], fixture.git("rev-parse", "HEAD"), "the leading snapshot is unchanged")
        self.assertEqual(fields[-1], str(len(ran)))

    def test_an_affected_stamp_without_a_count_never_reports_a_cached_count(self):
        fixture = StampFixture(self)
        fixture.edit_client_test()
        rc, output, first = fixture.run("client-affected")
        self.assertEqual(rc, 0, output)
        self.assertGreater(len(first), 0)
        stamp = fixture.stamp("tentura-affected-green-packages-client")
        stamp.write_text(" ".join(stamp.read_text().split()[:2]) + "\n")

        rc, output, ran = fixture.run("client-affected")
        self.assertEqual(rc, 0, output)
        self.assertEqual(len(ANY.findall(output)), 1, output)
        self.assertEqual(CACHED.findall(output), [], "a stamp without a count has none to report")
        self.assertEqual(counted(output), [("client-affected", len(ran))], output)

    def test_requiring_evidence_reruns_the_affected_selection_like_affected_full(self):
        # ALLOY_GATE_BASE=HEAD: the edit is uncommitted, so the diff against
        # HEAD is exactly the edited file, the same selection as the first run.
        for variable in ("RUN_TESTS_EVIDENCE", "ALLOY_GATE_BASE"):
            with self.subTest(variable=variable):
                fixture = StampFixture(self)
                fixture.edit_client_test()
                rc, output, first = fixture.run("client-affected")
                self.assertEqual(rc, 0, output)
                self.assertGreater(len(first), 0)
                value = "1" if variable == "RUN_TESTS_EVIDENCE" else fixture.git("rev-parse", "HEAD")

                rc, output, ran = fixture.run("client-affected", env={variable: value})
                self.assertEqual(rc, 0, output)
                self.assertEqual(ran, first, "the whole affected selection runs again")
                self.assertEqual(CACHED.findall(output), [], output)
                self.assertEqual(counted(output), [("client-affected", len(first))], output)

    def test_an_affected_run_that_selects_no_test_still_reports_zero(self):
        fixture = StampFixture(self)
        rc, output, ran = fixture.run("client-affected")
        self.assertEqual((rc, ran), (0, set()), output)
        self.assertEqual(counted(output), [("client-affected", 0)], output)

        rc, output, ran = fixture.run("client-affected")
        self.assertEqual((rc, ran), (0, set()), output)
        self.assertEqual(counted(output), [("client-affected", 0)], output)


if __name__ == "__main__":
    unittest.main()
