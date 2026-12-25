"""The runner's own tests judge behaviour, not host speed.

Each case runs an existing runner test unchanged, in a scratch copy of scripts/,
with the cleanup wrapper made slow (or broken) from the outside.

Run with python3 scripts/test_runner_tests_tolerate_slow_hosts.py.
"""

import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import unittest


SCRIPTS = Path(__file__).resolve().parent
WRAPPER = "run_with_test_cleanup.sh"

# The real wrapper, preceded and followed by the pauses of a loaded host.
SLOW_WRAPPER = """#!/usr/bin/env bash
echo run >> '{marker}'
sleep {startup}
'{real}' "$@"
rc=$?
sleep {cleanup}
exit "$rc"
"""

# A wrapper that accepts --timeout and never enforces it.
NO_DEADLINE_WRAPPER = """#!/usr/bin/env bash
echo run >> '{marker}'
while [[ $# -gt 0 && "$1" != -- ]]; do shift; done
shift
exec "$@"
"""

# How the retry test reports a run that the wrapper did not end: either another
# exit status than 124 was recorded, or the run outlived the test's own deadline.
MISSED_DEADLINE = (
    r"AssertionError: Lists differ: \['(?!124')\d+'\] != \['124'\]"
    r"|TimeoutExpired: Command '\['bash', 'scripts/run_tests\.sh'"
)

HANGING_RUNNER_TEST = (
    "ServerUnitRetryTest."
    "test_persistent_failures_get_one_retry_only_when_a_file_is_named"
)


class RunnerTestCase(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="tentura-slow-host-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.marker = self.root / "wrapper-calls"
        ignore = shutil.ignore_patterns("__pycache__")
        for copy in ("real", "copy"):
            shutil.copytree(SCRIPTS, self.root / copy / "scripts", ignore=ignore)

    def run_with_wrapper(self, template, test_file, *args, bound, **values):
        scripts = self.root / "copy" / "scripts"
        (scripts / WRAPPER).write_text(template.format(
            marker=self.marker,
            real=self.root / "real" / "scripts" / WRAPPER,
            **values,
        ))
        (scripts / WRAPPER).chmod(0o755)
        result = self.run_bounded(
            [sys.executable, str(scripts / test_file), "-v", *args],
            scripts.parent, bound,
        )
        self.assertTrue(self.marker.exists(), "the wrapper was never run")
        return result

    def run_bounded(self, command, cwd, bound):
        # Its own process group, so that a hang leaves no runner behind.
        process = subprocess.Popen(
            command, cwd=cwd, text=True, start_new_session=True,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        )
        try:
            stdout, stderr = process.communicate(timeout=bound)
        except subprocess.TimeoutExpired:
            self.fail(f"the runner test was still running after {bound} s")
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
                process.communicate()
        return subprocess.CompletedProcess(command, process.returncode, stdout, stderr)

    def assert_passed(self, result, count):
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"Ran {count} test", result.stderr)
        # A bare OK: nothing skipped and no expected failures.
        self.assertRegex(result.stderr, r"(?m)^OK$")


class SlowHostTest(RunnerTestCase):
    def test_analyzer_state_tests_pass_when_the_wrapper_takes_over_25_seconds(self):
        result = self.run_with_wrapper(
            SLOW_WRAPPER, "test_test_cleanup_analyzer_state.py",
            # 26 s in all: a run that a 25 s deadline cannot hold.
            startup=13, cleanup=13, bound=240,
        )
        self.assert_passed(result, 2)

    def test_hanging_runner_retry_test_passes_when_the_run_takes_over_6_seconds(self):
        result = self.run_with_wrapper(
            SLOW_WRAPPER, "test_run_tests_retry.py", HANGING_RUNNER_TEST,
            # 8 s in all: a run that a 6 s deadline cannot hold.
            startup=4, cleanup=4, bound=120,
        )
        self.assert_passed(result, 1)


class MissingDeadlineTest(RunnerTestCase):
    def test_hanging_runner_retry_test_fails_in_bounded_time(self):
        result = self.run_with_wrapper(
            NO_DEADLINE_WRAPPER, "test_run_tests_retry.py", HANGING_RUNNER_TEST,
            bound=120,
        )
        self.assertNotEqual(result.returncode, 0, result.stderr)
        self.assertIn("Ran 1 test", result.stderr)
        self.assertRegex(result.stderr, MISSED_DEADLINE)


if __name__ == "__main__":
    unittest.main()
