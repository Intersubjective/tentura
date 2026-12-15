#!/usr/bin/env python3
"""Rank the Alloy landing-gate checks by expected value of failing early.

The landing gate (Alloy `landing_gate:` in .alloy/recipes) stops at its first
red check. Alloy's `landing_gate_order:` runs the selected checks highest
`p_fail / cost` first from the JSON this script writes
(scripts/landing_gate_ranking.json); a missing or stale file keeps recipe
order. Regenerate it from the run history:

    python3 scripts/landing_gate_ranking.py            # write the JSON, print the table
    python3 scripts/landing_gate_ranking.py --simulate # also replay old vs new order

Data (read-only): .alloy/alloy.db `runs` (run ids, base / committed SHAs) and
the check logs in .alloy/logs/<run>/check-*.log (`$ cmd`, `purpose=`,
`exit=`; `cached=true` ones are skipped). A gate check is a `kind=regression`
log whose command and purpose are a recipe landing-gate check.

  * p_fail: share of executions where the check was red AND the gate stopped
    there (the last gate check of its round; a red the gate excused as
    pre-existing or flaky did not stop it). Beta-smoothed twice: towards the
    global gate stop rate with PRIOR pseudo-runs, then each touched-area
    bucket towards its command's rate with PRIOR pseudo-runs, so a command
    or bucket with few runs cannot jump to the top.
  * cost: median duration in seconds. Logs written since the streaming
    change name the start time (`check-<n>-<kind>-<start ms>.log`, mtime =
    end): exact. Older logs name the end time, so the duration is estimated
    as the gap to the previous artefact in the run's log dir. The JSON
    records `cost_source` (exact / estimated / mixed); when Alloy's stats
    tables record exact durations, read them here instead.
  * buckets: the areas (AREAS) the run's diff touched, from
    `git diff --name-only base..committed` when the run landed, else from
    which recipe gate entries ran. A client-only diff never selects a
    server check, so its stats are conditional by construction.
  * constraints (real dependencies, Alloy keeps them in order): the analyzer
    gates bootstrap code generation when it is missing (scripts/
    check-analysis.sh), so client-gates runs before client-affected and
    server-gates before server-unit / server-affected / server-fast /
    server-affected-db; server-fast (the cheap half of the server-affected
    split) always runs before server-affected-db. The pg suite needs no
    constraint: run_with_test_cleanup.sh queues every suite machine-wide,
    and the gate runs its checks one at a time.
"""

from __future__ import annotations

import argparse
import collections
import json
import os
import re
import sqlite3
import statistics
import subprocess
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PRIOR = 5.0
VERSION = 1
AREAS = {
    "client": ["packages/client/**"],
    "server": ["packages/server/**"],
    "migrations": ["packages/server/lib/data/database/migration/**"],
    "scripts": ["scripts/**", ".github/**"],
}
# (before, after, why): code generation the analyzer gates bootstrap.
CONSTRAINTS = [
    ("./scripts/run_tests.sh client-gates", "./scripts/run_tests.sh client-affected",
     "client-gates bootstraps client codegen when it is missing"),
    ("./scripts/run_tests.sh server-gates", "./scripts/run_tests.sh server-unit",
     "server-gates bootstraps server codegen when it is missing"),
    ("./scripts/run_tests.sh server-gates", "./scripts/run_tests.sh server-affected",
     "server-gates bootstraps server codegen when it is missing"),
    ("./scripts/run_tests.sh server-gates", "./scripts/run_tests.sh server-fast",
     "server-gates bootstraps server codegen when it is missing"),
    ("./scripts/run_tests.sh server-gates", "./scripts/run_tests.sh server-affected-db",
     "server-gates bootstraps server codegen when it is missing"),
    ("./scripts/run_tests.sh server-fast", "./scripts/run_tests.sh server-affected-db",
     "server-fast is the fail-fast half of the server-affected split"),
]
CHECK_LOG = re.compile(r"^check-(\d+)-(\w+)-(\d+)\.log$")


def glob_regex(glob: str) -> re.Pattern[str]:
    out, i = "", 0
    while i < len(glob):
        if glob.startswith("**/", i):
            out, i = out + "(?:.*/)?", i + 3
        elif glob.startswith("**", i):
            out, i = out + ".*", i + 2
        elif glob[i] == "*":
            out, i = out + "[^/]*", i + 1
        else:
            out, i = out + re.escape(glob[i]), i + 1
    return re.compile(out)


def areas_of(paths, areas=AREAS) -> set[str]:
    return {name for name, globs in areas.items()
            if any(glob_regex(g).fullmatch(p) for p in paths for g in globs)}


def bucket(areas: set[str]) -> str:
    return "+".join(sorted(areas)) or "other"


def recipe_gate(recipes: Path) -> list[dict]:
    """Landing-gate entries of the generated recipes, deduplicated:
    [{paths: [...], checks: [(cmd, purpose)]}]. A line-based read of the
    generator's fixed YAML layout (the repo has no PyYAML dependency)."""
    unique: dict[tuple, dict] = {}
    for path in sorted(recipes.glob("*.yaml")):
        entries, inside, key = [], False, None
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.startswith("landing_gate:"):
                inside = True
                continue
            if not inside:
                continue
            if line and not line.startswith(("-", " ")):
                break
            stripped = line.strip()
            if line.startswith("- paths:"):
                entries.append({"paths": [], "checks": []})
                key = "paths"
            elif stripped == "checks:":
                key = "checks"
            elif key == "paths" and stripped.startswith("- ") and entries:
                entries[-1]["paths"].append(stripped[2:].strip("'\""))
            elif key == "checks" and stripped.startswith("- cmd:") and entries:
                entries[-1]["checks"].append((stripped[len("- cmd:"):].strip(), ""))
            elif key == "checks" and stripped.startswith("purpose:") and entries and entries[-1]["checks"]:
                cmd, _ = entries[-1]["checks"][-1]
                entries[-1]["checks"][-1] = (cmd, stripped[len("purpose:"):].strip())
        for entry in entries:
            unique.setdefault((tuple(entry["paths"]), tuple(entry["checks"])), entry)
    return list(unique.values())


def read_header(path: Path) -> dict:
    with path.open(errors="replace") as handle:
        head = [handle.readline() for _ in range(6)]
    info = {"command": head[0][2:].rstrip("\n") if head[0].startswith("$ ") else head[0].rstrip("\n")}
    for line in head[1:]:
        if "=" in line:
            key, _, value = line.rstrip("\n").partition("=")
            info[key] = value
    return info


def run_executions(log_dir: Path, gate_checks: dict[str, str]) -> list[dict]:
    """Gate executions of one run, in order, with round, stop and duration."""
    artefacts = []
    for path in log_dir.iterdir():
        if path.is_file() and not path.name.endswith(".partial"):
            artefacts.append((path.stat().st_mtime, path.name, path))
    artefacts.sort()
    executions, round_id, previous_was_gate, previous_end = [], 0, False, None
    for end, name, path in artefacts:
        match = CHECK_LOG.match(name)
        info = read_header(path) if match else {}
        command = info.get("command", "")
        is_gate = bool(match) and match.group(2) == "regression" and command in gate_checks and (
            not gate_checks[command] or info.get("purpose", "") == gate_checks[command])
        if is_gate and "cached" not in info:
            if not previous_was_gate:
                round_id += 1
            start_ms = int(match.group(3)) / 1000
            exact = end - start_ms > 1.0
            duration = end - start_ms if exact else (end - previous_end if previous_end else None)
            executions.append({"command": command, "exit": info.get("exit"), "round": round_id,
                               "duration": duration, "exact": exact})
        previous_was_gate = is_gate
        previous_end = end
    for index, execution in enumerate(executions):
        last_of_round = index + 1 == len(executions) or executions[index + 1]["round"] != execution["round"]
        execution["stopped"] = execution["exit"] not in ("0", None) and last_of_round
    return executions


def touched(repo: Path, base: str | None, head: str | None) -> list[str] | None:
    if not base or not head:
        return None
    result = subprocess.run(["git", "-C", str(repo), "diff", "--name-only", f"{base}..{head}"],
                            capture_output=True, text=True, timeout=60)
    return result.stdout.split() if result.returncode == 0 else None


def collect(db: Path, logs: Path, recipes: Path, repo: Path, days: float, now: datetime) -> tuple[list[dict], list[dict]]:
    entries = recipe_gate(recipes)
    gate_checks = {cmd: purpose for entry in entries for cmd, purpose in entry["checks"]}
    since = (now - timedelta(days=days)).isoformat()
    connection = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
    rows = connection.execute(
        "SELECT run_id, base_commit, committed_sha, started_at FROM runs WHERE started_at >= ?", (since,)).fetchall()
    connection.close()
    samples = []
    for run_id, base, committed, started in rows:
        log_dir = logs / run_id
        if not log_dir.is_dir():
            continue
        executions = run_executions(log_dir, gate_checks)
        if not executions:
            continue
        paths = touched(repo, base, committed)
        if paths is not None:
            areas = areas_of(paths)
        else:
            ran = {e["command"] for e in executions}
            areas = set()
            for entry in entries:
                if ran & {cmd for cmd, _ in entry["checks"]}:
                    areas |= areas_of([p.replace("**", "x") for p in entry["paths"]])
        for execution in executions:
            samples.append({**execution, "run": run_id, "bucket": bucket(areas), "started": started})
    return samples, entries


def rank(samples: list[dict], now: datetime, prior: float = PRIOR) -> dict:
    by_command = collections.defaultdict(list)
    for sample in samples:
        by_command[sample["command"]].append(sample)
    total = len(samples)
    p0 = (sum(s["stopped"] for s in samples) / total) if total else 0.0
    commands = {}
    for command, rows in sorted(by_command.items()):
        fails = sum(r["stopped"] for r in rows)
        p_cmd = (fails + prior * p0) / (len(rows) + prior)
        durations = [r["duration"] for r in rows if r["duration"] is not None]
        exact = sum(r["exact"] for r in rows if r["duration"] is not None)
        cost = statistics.median(durations) if durations else None
        if cost is None:
            continue
        source = "exact" if exact == len(durations) else "estimated" if exact == 0 else "mixed"
        by_area = {"*": stats(p_cmd, cost, len(rows), fails, source)}
        per_bucket = collections.defaultdict(list)
        for row in rows:
            per_bucket[row["bucket"]].append(row)
        for name, bucket_rows in sorted(per_bucket.items()):
            bucket_fails = sum(r["stopped"] for r in bucket_rows)
            p_bucket = (bucket_fails + prior * p_cmd) / (len(bucket_rows) + prior)
            bucket_durations = [r["duration"] for r in bucket_rows if r["duration"] is not None]
            bucket_cost = statistics.median(bucket_durations) if len(bucket_durations) >= 3 else cost
            by_area[name] = stats(p_bucket, bucket_cost, len(bucket_rows), bucket_fails, source)
        commands[command] = {"by_area": by_area}
    constraints = [{"before": b, "after": a, "why": why} for b, a, why in CONSTRAINTS
                   if b in commands and a in commands]
    return {
        "version": VERSION,
        "generated_at": now.isoformat(timespec="seconds"),
        "generator": "scripts/landing_gate_ranking.py",
        "prior": {"global_stop_rate": round(p0, 4), "pseudo_runs": prior},
        "executions": total,
        "areas": AREAS,
        "commands": commands,
        "constraints": constraints,
    }


def stats(p_fail: float, cost: float, n: int, fails: int, source: str) -> dict:
    cost = max(cost, 1.0)
    return {"p_fail": round(p_fail, 4), "cost_s": round(cost, 1), "n": n, "fails": fails,
            "ratio_per_hour": round(p_fail / cost * 3600, 4), "cost_source": source}


def order(commands: list[str], ranking: dict, area: str) -> list[str]:
    """The order Alloy's gate_order picks (same rule, for --simulate and the
    printed table): highest p_fail/cost first among the checks whose
    prerequisites ran; a check that is the last one holding back a successor
    is ranked by the pair's combined ratio when that is higher."""
    def entry(command):
        by_area = ranking["commands"][command]["by_area"]
        return by_area.get(area) or by_area["*"]
    position = {c: i for i, c in enumerate(commands)}
    before = {c: {r["before"] for r in ranking["constraints"] if r["after"] == c and r["before"] in position}
              for c in commands}
    def ratio(p, cost):
        return p / max(cost, 1.0)

    def priority(c, placed):
        best = ratio(entry(c)["p_fail"], entry(c)["cost_s"])
        for successor, needs in before.items():
            if successor in placed or c not in needs or needs - placed - {c}:
                continue
            p_either = 1 - (1 - entry(c)["p_fail"]) * (1 - entry(successor)["p_fail"])
            best = max(best, ratio(p_either, entry(c)["cost_s"] + entry(successor)["cost_s"]))
        return best

    out, remaining = [], list(commands)
    while remaining:
        placed = set(out)
        ready = [c for c in remaining if before[c] <= placed]
        best = max(ready, key=lambda c: (priority(c, placed), -position[c]))
        out.append(best)
        remaining.remove(best)
    return out


def simulate(samples: list[dict], entries: list[dict], ranking: dict) -> dict:
    """Replay every gate round that stopped on a red check: seconds spent on
    green checks ahead of the red one in recipe order vs ranked order. The
    round's selection is every gate command the run ran plus the commands of
    the recipe entries its bucket touches; a check the round never ran is
    assumed green at its median cost (it might have failed too, so this is
    an estimate)."""
    recipe = []
    for entry in entries:
        for cmd, _ in entry["checks"]:
            if cmd not in recipe:
                recipe.append(cmd)
    by_run = collections.defaultdict(set)
    rounds = collections.defaultdict(list)
    for sample in samples:
        by_run[sample["run"]].add(sample["command"])
        rounds[(sample["run"], sample["round"])].append(sample)
    old_total = new_total = 0.0
    stopped_rounds = 0
    for (run, _), rows in rounds.items():
        stop = rows[-1]
        if not stop["stopped"]:
            continue
        area = stop["bucket"]
        touched_areas = set(area.split("+"))
        selected = set(by_run[run])
        for entry in entries:
            if areas_of([p.replace("**", "x") for p in entry["paths"]]) & touched_areas:
                selected |= {cmd for cmd, _ in entry["checks"]}
        selected_list = [c for c in recipe if c in selected and c in ranking["commands"]]
        if stop["command"] not in selected_list:
            continue
        observed = {r["command"]: r["duration"] or 0.0 for r in rows}

        def cost(command):
            if command in observed:
                return observed[command]
            by_area = ranking["commands"][command]["by_area"]
            return (by_area.get(area) or by_area["*"])["cost_s"]

        new = order(selected_list, ranking, area)
        old_total += sum(cost(c) for c in selected_list[: selected_list.index(stop["command"])])
        new_total += sum(cost(c) for c in new[: new.index(stop["command"])])
        stopped_rounds += 1
    return {"stopped_rounds": stopped_rounds,
            "minutes_before_red_recipe_order": round(old_total / 60, 1),
            "minutes_before_red_ranked_order": round(new_total / 60, 1)}


def table(ranking: dict, top: int = 10) -> str:
    rows = []
    for command, entry in ranking["commands"].items():
        for area, s in entry["by_area"].items():
            rows.append((s["ratio_per_hour"], command, area, s))
    rows.sort(key=lambda r: -r[0])
    lines = [f"{'ratio/h':>8} {'p_fail':>7} {'cost_s':>7} {'n':>4} {'fails':>5}  bucket / command"]
    for ratio, command, area, s in rows[:top]:
        lines.append(f"{ratio:8.4f} {s['p_fail']:7.4f} {s['cost_s']:7.0f} {s['n']:4d} {s['fails']:5d}  "
                     f"{area:<22} {command}")
    return "\n".join(lines)


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--db", type=Path, default=ROOT / ".alloy/alloy.db")
    ap.add_argument("--logs", type=Path, default=ROOT / ".alloy/logs")
    ap.add_argument("--recipes", type=Path, default=ROOT / ".alloy/recipes")
    ap.add_argument("--repo", type=Path, default=ROOT)
    ap.add_argument("--days", type=float, default=14.0,
                    help="history window; keep it inside the current loop policy (gate-only suites since 2026-11-29)")
    ap.add_argument("--out", type=Path, default=ROOT / "scripts/landing_gate_ranking.json")
    ap.add_argument("--simulate", action="store_true")
    ap.add_argument("--top", type=int, default=10)
    ap.add_argument("--holdout-days", type=float, default=0.0,
                    help="with --simulate: rank on the runs before the last N days, replay only those N days")
    args = ap.parse_args(argv)
    now = datetime.now(timezone.utc)
    samples, entries = collect(args.db, args.logs, args.recipes, args.repo, args.days, now)
    if not samples:
        print("no landing-gate executions found; not writing a ranking", file=sys.stderr)
        return 1
    ranking = rank(samples, now)
    tmp = args.out.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(ranking, indent=1, sort_keys=False) + "\n", encoding="utf-8")
    os.replace(tmp, args.out)
    print(f"{ranking['executions']} gate executions, global stop rate {ranking['prior']['global_stop_rate']}; "
          f"wrote {args.out}")
    print(table(ranking, args.top))
    if args.simulate:
        print("in-sample:", json.dumps(simulate(samples, entries, ranking)))
        if args.holdout_days:
            cut = (now - timedelta(days=args.holdout_days)).isoformat()
            train = [x for x in samples if x["started"] < cut]
            test = [x for x in samples if x["started"] >= cut]
            if train and test:
                print(f"holdout (rank on {len(train)} executions, replay the last {args.holdout_days:g} days):",
                      json.dumps(simulate(test, entries, rank(train, now))))
    return 0


if __name__ == "__main__":
    sys.exit(main())
