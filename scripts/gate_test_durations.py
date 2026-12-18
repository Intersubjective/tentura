#!/usr/bin/env python3
"""Longest-first order for the server suites of the affected landing gate.

`run_tests.sh server-affected[-db]` runs its server files in chunks of
TENTURA_TEST_CHUNK (80) with `dart test -j N`. `dart test` starts suites in
the order given, a few at a time, and a chunk ends when its slowest suite
does. In alphabetical order the long Postgres suites (test/agent/dev/*,
test/agent/conformance/*, test/bin/erase_user_pg_test.dart: 1-2.5 min each)
often start late in a chunk and run on alone. Ordering the selection by
measured duration, longest first, before it is chunked keeps the slots full:
a replay of the 41 main-lane server-affected-db gates of 2026-12-15..17 gave
about 12% less wall time for the pg group (7.7 h -> 6.7 h) with durations
known only from earlier gates. The order never changes which files run, with
which flags or in which chunk size: a stale or missing table only costs
balance.

  scripts/gate_test_durations.py order FILE...
      Prints the files (package-relative server test paths), each once per
      occurrence, longest measured first. Files the table does not know weigh
      the table's mean (most spans are 0 s, so the median would put a new,
      possibly long suite last); equal weights keep their given order.
  scripts/gate_test_durations.py update [--logs DIR] [--days N] [--out PATH]
      Rewrites the table from the Alloy check logs of server gate runs
      (default: <repo>/.alloy/logs, last 14 days): per file, the median of
      the seconds between its first and last line in the compact reporter
      output of a `dart test` run. Refresh it when the gates' slowest files
      change (new long suites, removed ones).
"""

from __future__ import annotations

import argparse
import json
import re
import statistics
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
TABLE = REPO / "scripts/gate_test_durations.json"
# Logs whose command is one of these server profiles (first line `$ <cmd>`).
SERVER_PROFILE = re.compile(r"^\$ \S*run_tests\.sh (?:-j \S+ )?server-(?:affected|affected-db|files|pg|unit)\b")
# `MM:SS +passed [~skipped] [-failed]: [loading ]test/<path>_test.dart...`
PROGRESS = re.compile(
    r"^(?:\x1b\[[0-9;]*m)?(\d+):(\d\d) \+\d+(?: ~\d+)?(?: -\d+)?: (?:loading )?(test/\S+?_test\.dart)\b"
)
DART_TEST = "[run-tests] dart test "


def spans(lines) -> dict[str, list[float]]:
    """Per file, its span (seconds from its first to its last progress line)
    in every `dart test` invocation of one server log."""
    out: dict[str, list[float]] = {}
    current: dict[str, list[int]] = {}

    def close() -> None:
        for name, (first, last) in current.items():
            out.setdefault(name, []).append(float(last - first))
        current.clear()

    for line in lines:
        if line.startswith(DART_TEST):
            close()
            continue
        match = PROGRESS.match(line)
        if not match:
            continue
        at = int(match.group(1)) * 60 + int(match.group(2))
        seen = current.setdefault(match.group(3), [at, at])
        seen[0] = min(seen[0], at)
        seen[1] = max(seen[1], at)
    close()
    return out


def update(logs: Path, days: float, out: Path) -> int:
    cutoff = time.time() - days * 86400
    samples: dict[str, list[float]] = {}
    used = 0
    for log in sorted(logs.glob("*/check-*.log")):
        try:
            if log.stat().st_mtime < cutoff:
                continue
            with log.open(encoding="utf-8", errors="replace") as handle:
                if not SERVER_PROFILE.match(handle.readline()):
                    continue
                found = spans(handle)
        except OSError:
            continue
        used += 1
        for name, values in found.items():
            samples.setdefault(name, []).extend(values)
    if not samples:
        print(f"gate_test_durations: no server gate output in {logs}", file=sys.stderr)
        return 1
    table = {name: round(statistics.median(values), 1) for name, values in sorted(samples.items())}
    out.write_text(json.dumps({
        "_about": "Seconds per server test file in local landing gates (median span in the "
                  "compact reporter output); scripts/gate_test_durations.py orders "
                  "server-affected chunks longest first with it. Regenerate with "
                  "`scripts/gate_test_durations.py update`.",
        "_generated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "_logs": used,
        "server": table,
    }, indent=1) + "\n", encoding="utf-8")
    print(f"gate_test_durations: {len(table)} files from {used} logs -> {out}")
    return 0


def order(files: list[str], table: dict[str, float]) -> list[str]:
    """[files] longest first; unknown files weigh the table's mean; a stable
    sort keeps the given order among equal weights. A permutation of [files]
    by construction (duplicates included)."""
    known = [float(v) for v in table.values() if isinstance(v, (int, float))]
    default = statistics.fmean(known) if known else 0.0

    def weight(name: str) -> float:
        value = table.get(name)
        return float(value) if isinstance(value, (int, float)) else default

    return sorted(files, key=lambda name: -weight(name))


def load(path: Path) -> dict[str, float]:
    try:
        table = json.loads(path.read_text(encoding="utf-8")).get("server")
    except (OSError, ValueError, AttributeError):
        return {}
    return table if isinstance(table, dict) else {}


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    o = sub.add_parser("order")
    o.add_argument("--table", type=Path, default=TABLE)
    o.add_argument("files", nargs="*")
    u = sub.add_parser("update")
    u.add_argument("--logs", type=Path, default=REPO / ".alloy/logs")
    u.add_argument("--days", type=float, default=14.0)
    u.add_argument("--out", type=Path, default=TABLE)
    args = parser.parse_args(argv)
    if args.command == "update":
        return update(args.logs, args.days, args.out)
    for name in order(args.files, load(args.table)):
        print(name)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
