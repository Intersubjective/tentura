#!/usr/bin/env python3
"""Record or verify the landing-gate lane acceptance measurements.

On the owner host with the required test services running:
    systemd-run --user --scope --slice=alloy.slice \
      python3 scripts/verify_landing_gate_lanes.py --record /tmp/tentura-lane-evidence

The output directory must be new. It retains the full logs, command results,
wall times, and the slice's memory.peak after each run. Recording reserves
both test locks before timing begins. --verify checks a recording again
without launching any suites. Use --include-server-unit only after that suite
has passed the interference audit.
"""

import argparse
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
import uuid


ROOT = Path(__file__).resolve().parent.parent
PROFILES = ("server-mr", "client-all")
MEMORY_CEILING = 43 * 1024**3
TEMP_ARTIFACT = r"(?:dart_test\.kernel|flutter_tools\.)"
FILE_ERROR = r"(?:cannot open file|no such file|failed to load)"
KERNEL_ERROR = re.compile(
    rf"kernel[- ]sweep.{{0,30}}(?:failure|error)|"
    rf"{TEMP_ARTIFACT}[^\r\n]*{FILE_ERROR}|{FILE_ERROR}[^\r\n]*{TEMP_ARTIFACT}",
    re.I,
)
MEMORY_LINE = re.compile(
    r"\bMemAvailable\b\s*[:=]?\s*[1-9][0-9,]*.*"
    r"(?:(?:-j\b|\bjobs\b|\bj=)\s*[:=]?\s*[1-9][0-9]*\b)", re.I,
)


def memory_slice():
    for line in Path("/proc/self/cgroup").read_text().splitlines():
        if line.startswith("0::"):
            path = Path(line.removeprefix("0::"))
            for candidate in (path, *path.parents):
                if candidate.name == "alloy.slice":
                    root = Path("/sys/fs/cgroup") / candidate.relative_to("/")
                    peak, high = root / "memory.peak", root / "memory.high"
                    if peak.is_file() and high.is_file() and high.read_text().strip().isdigit():
                        return root
    raise SystemExit("Run the recorder in alloy.slice with numeric memory.high and memory.peak support.")


def reserve_test_lanes():
    held = os.environ.get("TENTURA_TEST_LOCK_HELD")
    if held == "both" and not os.environ.get("TENTURA_TEST_LOCK"):
        return
    if held:
        raise SystemExit("Start the recorder outside a single lane or custom test lock.")
    wrapper = str(ROOT / "scripts/run_with_test_cleanup.sh")
    env = os.environ.copy()
    env.pop("TENTURA_TEST_LANE", None)
    env.pop("TENTURA_TEST_LOCK", None)
    # Each suite has its own deadlines and writes progress to a separate log.
    os.execve(wrapper, [wrapper, "--timeout", "1d", "--inactivity", "0s", "--",
                        sys.executable, *sys.argv], env)


def observe(profile, status, *argv):
    # Each launch publishes its own record. The collector reads only complete
    # events even if the runner was stopped during a write.
    event = Path(os.environ["LANE_ACCEPTANCE_EVENTS"]) / f"{uuid.uuid4().hex}.json"
    pending = event.with_suffix(".tmp")
    pending.write_text(json.dumps({
        "profile": profile, "status": int(status), "argv": argv, "cwd": os.getcwd(),
    }))
    pending.replace(event)


def recording_env(base_env):
    for tool in ("dart", "flutter", "node"):
        if not shutil.which(tool, path=base_env["PATH"]):
            raise SystemExit(f"The gate recorder requires {tool} on PATH.")
    return {
        **base_env,
        "LANE_ACCEPTANCE_SCRIPT": str(Path(__file__).resolve()),
        "LANE_ACCEPTANCE_PYTHON": sys.executable,
    }


def record_run(repo, output, label, commands, env, run_limit, read_peak, high):
    events = output / f"{label}-events"
    events.mkdir()
    log_name = f"{label}.log"
    statuses = []
    start = time.monotonic()
    with (output / log_name).open("w") as log:
        for profiles in commands:
            completed = subprocess.run(
                ["timeout", "--kill-after=20s", f"{run_limit}s",
                 "bash", "scripts/run_tests.sh", *profiles],
                cwd=repo, env={**env, "LANE_ACCEPTANCE_EVENTS": str(events)},
                stdout=log, stderr=subprocess.STDOUT, timeout=run_limit + 25,
            )
            statuses.append(completed.returncode)
    seconds = time.monotonic() - start
    jobs = {}
    for path in events.glob("*.json"):
        event = json.loads(path.read_text())
        jobs.setdefault(event["profile"], []).append(event["status"])
    return {
        "label": label,
        "log": log_name,
        "seconds": seconds,
        "commands": list(map(list, commands)),
        "runner_statuses": statuses,
        "suite_statuses": jobs,
        "memory_peak": read_peak(),
        "memory_high": high,
    }


def record(repo, output, profiles, env, read_peak, high, *, serial_timeout=9000):
    env = recording_env(env)
    serial = record_run(
        repo, output, "serial", [(profile,) for profile in profiles],
        env, serial_timeout, read_peak, high,
    )
    combined_limit = max(1, math.ceil(serial["seconds"]) + 2)
    runs = [serial]
    for index in range(1, 4):
        runs.append(record_run(
            repo, output, f"combined-{index}", [profiles],
            env, combined_limit, read_peak, high,
        ))
    (output / "measurements.json").write_text(json.dumps(runs, indent=2) + "\n")
    return runs


def verify(output, runs, profiles):
    if [run.get("label") for run in runs] != ["serial", "combined-1", "combined-2", "combined-3"]:
        return ["Expected one serial run followed by exactly three consecutive combined runs."]
    serial = runs[0]
    problems = []
    for run in runs:
        label = run["label"]
        log_path = output / run["log"]
        transcript = log_path.read_text() if log_path.is_file() else ""
        if not transcript:
            problems.append(f"{label}: missing suite log")
        if KERNEL_ERROR.search(transcript):
            problems.append(f"{label}: kernel or sweep error in {log_path.name}")
        expected_commands = [[profile] for profile in profiles] if run is serial else [list(profiles)]
        if run["commands"] != expected_commands or len(run["runner_statuses"]) != len(expected_commands):
            problems.append(f"{label}: incomplete or incorrect command sequence")
        statuses = run["suite_statuses"]
        if set(statuses) != set(profiles) or not all(statuses.values()):
            problems.append(f"{label}: expected results for {', '.join(profiles)}; saw {', '.join(statuses)}")
        else:
            if bool(any(run["runner_statuses"])) != any(any(statuses[p]) for p in profiles):
                problems.append(f"{label}: runner verdict disagrees with suite results")
            for profile in profiles:
                serial_status = serial["suite_statuses"].get(profile, [])
                if len(statuses[profile]) != len(serial_status) or bool(any(statuses[profile])) != bool(any(serial_status)):
                    problems.append(f"{label}: {profile} differed from the serial result")
        if (not math.isfinite(run["seconds"]) or run["seconds"] <= 0
                or (run is not serial and run["seconds"] >= serial["seconds"])):
            problems.append(f"{label}: wall time {run['seconds']:.3f}s must beat serial {serial['seconds']:.3f}s")
        if run is serial:
            continue
        if not 0 < run["memory_peak"] < min(run["memory_high"], MEMORY_CEILING):
            problems.append(f"{label}: memory peak {run['memory_peak']} reached the slice limit")
        memory_lines = [line for line in transcript.splitlines() if MEMORY_LINE.search(line)]
        shared = re.compile(r"shared[-_ ]instance|server-mr|pg-serial", re.I)
        cpu = re.compile(r"\bcpu\b|client-all", re.I)
        if not any(shared.search(a) and cpu.search(b) and a != b for a in memory_lines for b in memory_lines):
            problems.append(f"{label}: missing per-lane MemAvailable and -j observations")
    return problems


def main():
    if sys.argv[1:2] == ["--observe"]:
        observe(*sys.argv[2:])
        return 0
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--record", type=Path)
    mode.add_argument("--verify", type=Path)
    parser.add_argument("--include-server-unit", action="store_true")
    args = parser.parse_args()
    profiles = (*PROFILES, "server-unit") if args.include_server_unit else PROFILES
    if args.record:
        root = memory_slice()
        reserve_test_lanes()
        high = int((root / "memory.high").read_text())
        output = args.record.resolve()
        output.mkdir()
        runs = record(ROOT, output, profiles, os.environ,
                      lambda: int((root / "memory.peak").read_text()), high)
    else:
        output = args.verify
        runs = json.loads((output / "measurements.json").read_text())
    problems = verify(output, runs, profiles)
    for problem in problems:
        print(problem, file=sys.stderr)
    if not problems:
        print(f"Recorded landing-gate acceptance checks passed. Evidence in {output}")
    return bool(problems)


if __name__ == "__main__":
    sys.exit(main())
