"""Run the real profile and selectors with a recording Dart or Flutter CLI."""

import json
import os
import subprocess
from pathlib import Path

# The call log doubles as the per-file attempt counter across runner processes.
RUNNER = r"""#!/usr/bin/env python3
import json
import os
from pathlib import Path
import signal
import sys

log = Path(os.environ['CALLS'])
previous = [json.loads(line) for line in log.read_text().splitlines()]
files = [arg for arg in sys.argv[2:] if not arg.startswith('-') and arg.endswith('_test.dart')]
with log.open('a') as stream:
    print(json.dumps([Path(sys.argv[0]).name, *sys.argv[1:]]), file=stream)

if os.environ['HANG_RUNNER'] == '1':
    # No test has reported a failure. Block the entire command until the
    # cleanup wrapper terminates it, with a fallback alarm for a broken fixture.
    signal.alarm(4)
    signal.pause()

failures = json.loads(os.environ['FAILURES'])
failed = 0
for path in files:
    mode = failures.get(path)
    attempt = 1 + sum(call.count(path) for call in previous)
    if not mode or (mode in ('once', 'load_once') and attempt > 1):
        continue
    failed += 1
    if mode == 'load_once':
        print(f'00:01 +0 ~1 -{failed}: {path}: loading {path} [E]')
    elif mode != 'unnamed':
        name = 'flips' if attempt == 1 else 'still fails'
        print(f'00:0{attempt} +0 -{failed}: {path}: {name} [E]')
if failed:
    print('Some tests failed.')
    sys.exit(1)
print('All tests passed!')
"""


def run_gate(
    repo,
    profile,
    failures,
    *,
    chunk=80,
    env=None,
    wrapper_timeout=False,
    full_commands=False,
):
    scripts = repo / "scripts"
    wrapper = scripts / "run_with_test_cleanup.sh"
    # Shorten the requested deadline but leave timeout handling and termination
    # to the repository's actual cleanup wrapper. Record its status separately
    # because the profile reduces any failed chunk to exit code 1.
    command = 'exec "$@"\n'
    if wrapper_timeout:
        command = """"$REAL_WRAPPER" --timeout 1s -- "$@"
rc=$?
echo "$rc" >> "$WRAPPER_STATUS"
exit "$rc"
"""
    wrapper.write_text(
        '#!/bin/sh\nwhile [ "$1" != -- ]; do shift; done\nshift\n' + command
    )
    wrapper.chmod(0o755)
    runner = scripts / ("flutter" if profile == "client-affected" else "dart")
    runner.write_text(RUNNER)
    runner.chmod(0o755)
    log = scripts / "calls.jsonl"
    log.write_text("")
    result = subprocess.run(
        ["bash", "scripts/run_tests.sh", "-j", "1", profile],
        cwd=repo,
        check=False,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        timeout=60 if wrapper_timeout else 30,
        env={
            **(env or os.environ),
            "PATH": f"{scripts}:{repo / 'bin'}:{os.environ['PATH']}",
            "ALLOY_GATE_BASE": "",
            "RUN_TESTS_FRESH": "1",
            "AFFECTED_FULL": "1",
            "TENTURA_TEST_CHUNK": str(chunk),
            "REAL_WRAPPER": str(
                Path(__file__).resolve().parents[1] / "run_with_test_cleanup.sh"
            ),
            "WRAPPER_STATUS": str(scripts / "wrapper-status"),
            "HANG_RUNNER": "1" if wrapper_timeout else "0",
            "CALLS": str(log),
            "FAILURES": json.dumps(failures),
        },
    )
    commands = [json.loads(line) for line in log.read_text().splitlines()]
    if full_commands:
        return result, commands
    return result, [
        [arg for arg in cmd[2:] if arg.endswith("_test.dart")] for cmd in commands
    ]
