"""Isolated subprocess fixtures for the test runner and cleanup wrapper tests."""

import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time


ROOT = Path(__file__).resolve().parent.parent
WRAPPER = "scripts/run_with_test_cleanup.sh"
RUNNER = "scripts/run_tests.sh"
CLEANUP_FIXTURE = ROOT / "packages/server/test/support/cleanup_sweep_process_fixture.c"

SUITE = """#!/usr/bin/env python3
import os
from pathlib import Path
import sys
import time

root = Path(os.environ["LANE_TEST_FIXTURES"])
args = sys.argv[1:]
if Path(sys.argv[0]).name == "flutter":
    name = "client"
elif "--tags" in args:
    name = args[args.index("--tags") + 1]
elif "test/rss_test.dart" in args:
    name = "rss"
elif "test/pg_test.dart" in args:
    name = "pg-files"
else:
    name = "unit"

(root / (name + ".start")).write_text(str(time.monotonic_ns()))
deadline = time.monotonic() + 24
while (root / (name + ".hold")).exists() and time.monotonic() < deadline:
    time.sleep(0.02)
if (root / (name + ".hold")).exists():
    sys.exit("test fixture was never released")
delay = os.environ.get("LANE_TEST_SUITE_DELAY")
if delay:
    time.sleep(float(delay))
next_meminfo = os.environ.get("LANE_TEST_MEM_AFTER_" + name.upper())
if next_meminfo:
    (root / "meminfo").write_text(next_meminfo)
(root / (name + ".end")).write_text(str(time.monotonic_ns()))
"""


class LaneTestRepo:
    def __init__(self, case):
        self.case = case
        scratch = tempfile.TemporaryDirectory(prefix="test-runner-lanes-")
        case.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        for directory in ("bin", "tmp", "proc", "scripts", "packages/client/test",
                          "packages/server/test"):
            (self.root / directory).mkdir(parents=True)
        for script in (WRAPPER, RUNNER, "scripts/ci_select_tests.py", "scripts/test_tags.py"):
            shutil.copy2(ROOT / script, self.root / script)
        self.write_command("docker", "#!/bin/sh\nexit 1\n")
        for executable in ("dart", "flutter"):
            self.write_command(executable, SUITE)
        self.write_command(
            "node", '#!/bin/sh\ntest "$1" = test/support/browser/run_overlapping_dot_touch.mjs\n'
        )
        for name, tags in {
            "mr": ["pg", "mr"], "pg": ["pg"], "unit": [],
            "multi": ["pg", "multi-connection"], "rss": ["pg", "rss-isolated"],
        }.items():
            path = self.root / f"packages/server/test/{name}_test.dart"
            path.write_text(f"@Tags({tags!r})\nlibrary;\n" if tags else "library;\n")
        (self.root / "packages/client/test/widget_test.dart").write_text("library;\n")
        proc_view = self.root / "proc-view.so"
        subprocess.run(
            ["cc", "-O2", "-Wall", "-Wextra", "-Werror", "-shared", "-fPIC",
             "-DCLEANUP_PROC_VIEW", str(CLEANUP_FIXTURE), "-ldl", "-o", str(proc_view)],
            capture_output=True, text=True, timeout=10, check=True,
        )
        self.env = {
            "HOME": os.environ["HOME"],
            "PATH": f"{self.root / 'bin'}:{os.environ['PATH']}",
            "LC_ALL": "C",
            "TMPDIR": str(self.root / "tmp"),
            "XDG_CACHE_HOME": str(self.root / "cache"),
            "TENTURA_TEST_CLEANUP_SYSTEM_TMP": str(self.root / "tmp"),
            "SELFTEST_ISOLATED": "1",
            "TEST_INACTIVITY_TIMEOUT": "0",
            "LD_PRELOAD": str(proc_view),
            "CLEANUP_SWEEP_PROC_VIEW": str(self.root / "proc"),
            "LANE_TEST_FIXTURES": str(self.root),
        }

    def write_command(self, name, source):
        path = self.root / "bin" / name
        path.write_text(source)
        path.chmod(0o755)
        return path

    def run(self, *args, env=None, timeout=12):
        return subprocess.run(
            args, cwd=self.root, env={**self.env, **(env or {})},
            text=True, capture_output=True, timeout=timeout,
        )

    def start(self, label, *args, cwd=None, env=None):
        log = self.root / f"{label}.log"
        with log.open("w") as output:
            process = subprocess.Popen(
                args, cwd=cwd or self.root, env={**self.env, **(env or {})},
                stdout=output, stderr=subprocess.STDOUT, start_new_session=True,
            )
        self.case.addCleanup(self.stop, process)
        return process, log

    def stop(self, process):
        for hold in self.root.glob("*.hold"):
            hold.unlink()
        try:
            process.wait(timeout=8)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=3)

    def hold(self, suite):
        (self.root / f"{suite}.hold").touch()

    def release(self, suite):
        (self.root / f"{suite}.hold").unlink()

    def event(self, suite, event):
        return self.root / f"{suite}.{event}"

    def wait_for(self, predicate, *, reason, timeout=5):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if predicate():
                return
            time.sleep(0.02)
        logs = "\n".join(f"{p.name}:\n{p.read_text()}" for p in self.root.glob("*.log"))
        self.case.fail(f"{reason}\n{logs}")

    def wait_for_shared_lock_queue(self, log):
        waiting = re.compile(r"\b(?:queued|queueing|queuing|waiting|wait)\b", re.I)
        resource = re.compile(r"shared[-_ ]instance|postgres.{0,8}meritrank", re.I)
        holder = re.compile(
            r"\b(?:holder\b.*\bserver-mr\b|pid[ =:]+[1-9]\d*\b.*"
            r"\bdart\s+test\b.*--tags(?:=|\s+)mr\b)",
            re.I,
        )

        def identified_holder():
            return any(
                waiting.search(line) and resource.search(line) and holder.search(line)
                for line in log.read_text().splitlines()
            )

        self.wait_for(
            identified_holder,
            reason="The waiter must name the shared-instance lock and its actual MeritRank holder.",
        )
