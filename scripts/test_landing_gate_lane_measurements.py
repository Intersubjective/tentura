"""Check the gate measurement contract with short commands and controlled peaks."""

import copy
import json
import os
from pathlib import Path
import subprocess
import sys
import unittest

from lane_test_fixture import LaneTestRepo
from verify_landing_gate_lanes import MEMORY_CEILING, PROFILES, record, recording_env
from verify_landing_gate_lanes import __file__ as VERIFIER


WITH_SERVER_UNIT = (*PROFILES, "server-unit")

class LandingGateLaneMeasurementsTest(unittest.TestCase):
    def test_recording_preserves_sdk_and_node_discovery(self):
        def find(tool, env):
            return Path(subprocess.check_output(
                ["which", tool], env=env, text=True, timeout=5,
            ).strip())

        env = recording_env(os.environ)
        for tool in ("flutter", "dart", "node"):
            with self.subTest(tool=tool):
                actual = find(tool, env)
                self.assertEqual(actual, find(tool, os.environ))
                self.assertTrue(actual.resolve().is_file())
                if tool == "flutter":
                    self.assertTrue((actual.resolve().parent / "cache/dart-sdk").is_dir())

    def replay(self, output, runs, *options):
        (output / "measurements.json").write_text(json.dumps(runs))
        return self.verify_recording(output, *options)

    @staticmethod
    def verify_recording(output, *options):
        return subprocess.run(
            [sys.executable, VERIFIER, "--verify", str(output), *options],
            text=True, capture_output=True, timeout=5,
        )

    def assert_replay_detects_each_bad_measurement(self, output, control):
        options = ("--include-server-unit",)
        for run in control:
            self.assertEqual(run["suite_statuses"], {
                "server-mr": [0], "client-all": [0, 0], "server-unit": [0],
            }, run)
        clean = self.replay(output, control, *options)
        self.assertEqual(clean.returncode, 0, clean.stderr)

        short = self.replay(output, control[:-1], *options)
        self.assertEqual(short.returncode, 1, short.stderr)
        self.assertIn("exactly three consecutive combined runs", short.stderr)

        for field, rejected, diagnostic in (
            ("suite_statuses", {"server-mr": [0], "client-all": [0, 0], "server-unit": [1]},
             "server-unit differed from the serial"),
            ("suite_statuses", {"server-mr": [0], "client-all": [0, 0]},
             "expected results for server-mr, client-all, server-unit"),
            ("seconds", control[0]["seconds"], "must beat serial"),
            ("memory_peak", MEMORY_CEILING, "reached the slice limit"),
        ):
            changed = copy.deepcopy(control)
            changed[-1][field] = rejected
            result = self.replay(output, changed, *options)
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertIn(f"combined-3: ", result.stderr)
            self.assertIn(diagnostic, result.stderr)

        log = output / "combined-2.log"
        original_log = log.read_text()
        for artifact in ("dart_test.kernel.repro", "flutter_tools.repro/app.dill"):
            log.write_text(original_log + f"Cannot open file /tmp/{artifact}\n")
            broken_kernel = self.replay(output, control, *options)
            self.assertEqual(broken_kernel.returncode, 1, broken_kernel.stderr)
            self.assertIn("combined-2: kernel or sweep error", broken_kernel.stderr)
        log.write_text(original_log + "Cannot open file /sdk/cache/dart-sdk/lib/core/core.dart\n")
        unrelated = self.replay(output, control, *options)
        self.assertEqual(unrelated.returncode, 0, unrelated.stderr)
        log.write_text("\n".join(line for line in original_log.splitlines() if " cpu " not in line))
        missing_lane = self.replay(output, control, *options)
        self.assertEqual(missing_lane.returncode, 1, missing_lane.stderr)
        self.assertIn("combined-2: missing per-lane MemAvailable and -j", missing_lane.stderr)

    def test_recorded_combined_runs_match_the_serial_suites_and_satisfy_the_gate(self):
        fixture = LaneTestRepo(self)
        controls = fixture.root / "control-recording"
        controls.mkdir()
        control = record(
            fixture.root, controls, WITH_SERVER_UNIT,
            {**fixture.env, "LANE_TEST_SUITE_DELAY": "1.5"},
            lambda: MEMORY_CEILING - 1, MEMORY_CEILING, serial_timeout=10,
        )
        self.assert_replay_detects_each_bad_measurement(controls, control)

        repo = LaneTestRepo(self)
        output = repo.root / "recording"
        output.mkdir()
        runs = record(
            repo.root, output, PROFILES, {**repo.env, "LANE_TEST_SUITE_DELAY": "1.5"},
            lambda: MEMORY_CEILING - 1, MEMORY_CEILING, serial_timeout=15,
        )
        self.assertEqual(runs[0]["suite_statuses"], {
            "server-mr": [0], "client-all": [0, 0],
        }, (output / "serial.log").read_text())
        replay = self.verify_recording(output)
        self.assertEqual(replay.returncode, 0, replay.stderr)


if __name__ == "__main__":
    unittest.main()
