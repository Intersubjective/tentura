#!/usr/bin/env python3
"""Install and rank the concurrent check in the locally generated Alloy recipes."""

import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import shlex
import stat
import tempfile

import yaml


ROOT = Path(__file__).resolve().parent.parent
RANKING = Path("scripts/landing_gate_lane_ranking.json")
CLIENT_GATE = re.compile(
    r"(?m)^( +)- cmd: \./scripts/run_tests\.sh (?:server-mr )?client-affected\n"
    r"\1  purpose: [^\n]*\n\1  timeout_minutes: \d+"
)


def recipe_updates():
    updates = {}
    for path in sorted((ROOT / ".alloy/recipes").glob("*.yaml")):
        original = path.read_text()
        recipe = yaml.safe_load(original)
        if recipe.get("landing_gate_order", {}).get("ranking") != str(RANKING):
            continue
        # Preserve the generated recipe's other gates, base rerun and setup.
        updated, changed = CLIENT_GATE.subn(
            r"\1- cmd: ./scripts/run_tests.sh server-mr client-affected\n"
            r"\1  purpose: MeritRank and affected client tests in concurrent lanes\n"
            r"\1  timeout_minutes: 55",
            original,
        )
        if changed != 1:
            raise SystemExit(f"Expected one affected-client gate in {path}")
        updates[path] = updated
    if not updates:
        raise SystemExit("Generate the project Alloy recipes before installing the landing gate.")
    return updates


def build_ranking(recipes, include_server_unit):
    commands = {}
    stages = []
    for source in recipes:
        recipe = yaml.safe_load(source)
        for gate in recipe["landing_gate"]:
            for check in gate["checks"]:
                command = check["cmd"]
                profiles = shlex.split(command)[1:]
                concurrent = profiles[:2] in (
                    ["server-mr", "client-all"], ["server-mr", "client-affected"],
                )
                if concurrent and include_server_unit and "server-unit" not in profiles:
                    command += " server-unit"
                if command in commands:
                    continue
                # With no measured failure rates, ties retain recipe order.
                commands[command] = {"by_area": {"*": {
                    "p_fail": 0, "cost_s": 60 * check["timeout_minutes"],
                }}}
                if concurrent:
                    stages.append({"mode": "concurrent", "commands": [command]})
    return {
        "version": 1,
        "generated_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "commands": commands,
        "stages": stages,
    }


def publish(destination, contents):
    if destination.exists():
        if destination.read_text() == contents:
            return
        mode = stat.S_IMODE(destination.stat().st_mode)
    else:
        mode = 0o644
    with tempfile.NamedTemporaryFile(mode="w", dir=destination.parent, delete=False) as output:
        temporary = Path(output.name)
        try:
            output.write(contents)
            output.close()
            temporary.chmod(mode)
            temporary.replace(destination)
        finally:
            temporary.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dry-run", action="store_true", help="print the ranking")
    parser.add_argument("--include-server-unit", action="store_true",
                        help="preview the server-unit opt-in stage")
    args = parser.parse_args()
    if args.include_server_unit and not args.dry_run:
        parser.error("--include-server-unit previews a plan and requires --dry-run")
    updates = recipe_updates()
    ranking = json.dumps(build_ranking(updates.values(), args.include_server_unit), indent=2) + "\n"
    if args.dry_run:
        print(ranking, end="")
        return
    for path, contents in updates.items():
        publish(path, contents)
    publish(ROOT / RANKING, ranking)


if __name__ == "__main__":
    main()
