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


if __name__ == "__main__":
    unittest.main()
