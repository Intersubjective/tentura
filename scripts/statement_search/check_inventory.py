#!/usr/bin/env python3
"""Validate the reviewed statement-search handoff against a source checkout."""

import argparse
import hashlib
import json
import re
import subprocess
import sys
from collections import defaultdict
from datetime import date
from pathlib import Path

PLANS = "docs/plans"
CONTRACT = f"{PLANS}/statement-search"
MIGRATIONS = "packages/server/lib/data/database/migration"
SCHEMA = "packages/client/lib/data/gql/schema.graphql"
MCP = "packages/server/lib/api/controllers/mcp"
CATEGORIES = {
    "serverReaders",
    "writes",
    "clientDocuments",
    "schemaFields",
    "hasura",
    "jobs",
    "mcpTools",
    "tests",
    "fixtures",
    "seeds",
    "persistedKeys",
    "legal",
    "deepLinks",
    "telemetry",
    "migrations",
}
# Match complete identifiers (including SQL columns and Dart camelCase). Do not
# treat ordinary personal tags, room / hierarchy permissions or OAuth scopes as
# evidence. Include the generated server graph, but not unrelated generated outputs.
LEGACY = (
    r"\w*(?:capability|person_?top_?capabilities|help[_-]?tag|help_?type|"
    r"primary_?need|private_?label|subjective_?tag|tag_?(?:projection|evidence|explanation|slug)|"
    r"witness_?window|band_?candidate|routing_?(?:tag|mute|attest)|invite_?seed_?(?:prompt|attest)|forward_?(?:band|context|reason)|"
    r"invitePromptStates|person_?friend_?context|prioritize_?slugs|closureSaveAcknowledgements|revokeAcknowledgement)\w*"
    r'|\.needs\b|\bneeds\s*[:=]|["\x27]needs["\x27]'
)


def require(ok, label):
    if not ok:
        raise ValueError(label)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def references(root):
    """Count source hits per owner boundary, recording operation names separately."""
    command = [
        "rg",
        "--no-config",
        "-j4",
        "--no-unicode",
        "--no-ignore",
        "-i",
        "-o",
        "--no-heading",
        "--with-filename",
        "--no-line-number",
        "-g",
        "*.{dart,graphql,gql,sql,json,arb,html,py,sh,md,js,ts,yaml,yml}",
        "-g",
        "!*.{g,freezed,gr,config,schema,gql}.dart",
        "-g",
        "packages/server/lib/app/di.config.dart",
        "-g",
        "!_g/",
        "-g",
        "!_bundle/",
        "-g",
        "!l10n*.dart",
        "-g",
        "!build/",
        "-g",
        "!.dart_tool/",
        "-g",
        "!node_modules/",
        LEGACY,
        "lib",
        "sql",
        "hasura",
        "packages/server/lib",
        "packages/server/bin",
        "packages/server/assets",
        "packages/server/tool",
        "packages/server/test",
        "packages/client/lib",
        "packages/client/l10n",
        "packages/client/test",
        "packages/client/integration_test",
        "packages/landing",
        "scripts/seed_society",
    ]
    hits = defaultdict(list)
    for line in subprocess.check_output(command, cwd=root, text=True).splitlines():
        path, symbol = line.split(":", 1)
        # The graph is absent before code generation; prompt registration is
        # intentional, while any engine dependency is a new, unreviewed hit.
        if path == "packages/server/lib/app/di.config.dart" and re.fullmatch(
            r"invite_?seed_?(?:prompt_?(?:port|repository)|attestation_?case)", symbol, re.I
        ):
            continue
        hits[path].append(symbol.strip())
    return hits


def operations(path, text):
    if path == SCHEMA:
        for line in text.splitlines():
            field = re.match(r"^  (\w+)\s*[:(]", line)
            if field and re.search(LEGACY, line, re.IGNORECASE):
                yield field[1]
    elif path.endswith((".graphql", ".gql")):
        yield from re.findall(r"\b(?:query|mutation|subscription|fragment)\s+(\w+)", text)
    elif "/controllers/graphql/" in path:
        for name in re.findall(r"GraphQLObjectField\(\s*'([^']+)'", text):
            if re.search(LEGACY, name, re.IGNORECASE) or name in {
                "beaconCreate",
                "beaconChildCreate",
                "beaconUpdate",
                "beaconUpdateDraft",
                "beaconBudFromPost",
                "beaconOfferHelp",
                "evaluationSubmit",
            }:
                yield name


def local(root, path):
    file = root / path
    require(
        not Path(path).is_absolute()
        and ".." not in Path(path).parts
        and file.resolve().is_relative_to(root)
        and file.is_file(),
        f"missing or external: {path}",
    )
    return file


def positive(number):
    return type(number) is int and number > 0


def versioned(record, owners, label):
    require(
        positive(record.get("version")) and record.get("owner") in owners,
        f"{label}: version or owner {record.get('owner')}",
    )


def dated(record, label):
    require(
        re.fullmatch("[a-f0-9]{9,40}", record["commit"])
        and date.fromisoformat(record["date"]).isoformat() == record["date"],
        label,
    )


def check_baselines(root, baselines):
    migrations = baselines["migrations"]
    dated(migrations, "migrations")
    registry = (root / MIGRATIONS / "_migrations.dart").read_text()
    ids = re.findall(r"^  (m\d{4}[a-z]?),$", registry, re.MULTILINE)
    head = migrations["head"]
    require(
        head in ids and migrations["registered"] == ids[: ids.index(head) + 1],
        f"migration registry through {head}",
    )
    coverage = root / PLANS / "mcp-coverage.json"
    mcp = baselines["mcpCoverage"]
    dated(mcp, "mcpCoverage")
    require(
        mcp["sha256"] == digest(coverage)
        and mcp["version"] == json.loads(coverage.read_text())["version"],
        "mcpCoverage drift",
    )
    return {f"{MIGRATIONS}/{name}.dart" for name in migrations["registered"]}


def check_links(root, inventory, owners, plan):
    packets = inventory["packets"]
    require(packets.keys() == owners, f"packet index: {owners ^ packets.keys()}")
    for key, entry in packets.items():
        section = plan.split(f"### {key} ·")[1].split("### ")[0]
        cmd = re.search(
            r"scripts/run_tests.sh (server|client)-files (test/statement_search/\w+_test\.dart)",
            section,
        )
        require(
            cmd
            and entry["test"] == f"packages/{cmd[1]}/{cmd[2]}"
            and entry["contract"] == f"{PLANS}/capability-alloy.md#packet-{key.lower()}"
            and f'id="packet-{key.lower()}"' in plan,
            f"packet {key}",
        )
    gallery = (root / PLANS / "capability-ui.md").read_text()
    anchor = re.compile(r"packages/client/lib/[\w./-]+\.dart\b")
    panels = inventory["panels"]
    dated(inventory["revalidation"], "gallery revalidation")
    for number in range(1, 51):
        key = f"{number:02}"
        panel = panels.get(key, {})
        line = re.search(rf"^\| \[{key} ·.*$", gallery, re.MULTILINE)
        paths = panel.get("anchors", [])
        require(
            line
            and paths
            and sorted(paths) == sorted(anchor.findall(line[0]))
            and panel.get("owners")
            and owners.issuperset(panel["owners"])
            and all((root / p).is_file() for p in paths),
            f"panel {key}: {panel}",
        )
    require(len(panels) == 50, "unexpected panel")
    for path in set(anchor.findall(gallery)):
        local(root, path)


def check_sources(root, rows, owners, historical, advertised):
    missing = CATEGORIES - {r["category"] for r in rows}
    require(not missing, f"missing categories: {missing}")
    sources = {}
    reviewed = {}
    tools = set()
    for row in rows:
        path, symbol = row["path"], row["symbol"]
        label = f"{row['category']} {path}#{symbol} owner {row['owner']}"
        require(row["owner"] in owners and row["decision"] in ("preserve", "remove"), label)
        if row.get("hits") == 0:
            require(
                path in row["scannedPaths"]
                and all(
                    (root / p).exists() and (root / p).resolve().is_relative_to(root)
                    for p in row["scannedPaths"]
                ),
                label,
            )
            continue
        if path not in sources:
            sources[path] = local(root, path).read_text()
        require(symbol and symbol in sources[path], label)
        if "hits" in row:
            reviewed[path] = row["hits"]
            ops = set(operations(path, sources[path]))
            diff = ops.symmetric_difference(row.get("operations", []))
            require(not diff, f"{path}: uncovered or stale operations {diff}")
        if row["category"] == "mcpTools":
            tools.add(row.get("tool", symbol))
    require(tools == advertised, f"MCP inventory differs from tools/list: {tools ^ advertised}")
    # Literal registrations and the generated names in knowledge writes must
    # be reviewed even in an offline checkout, before the live PG replay.
    for file in (root / MCP).rglob("*.dart"):
        text = file.read_text()
        names = set(re.findall(r"['\"](tentura_\w+)['\"]\s*:", text))
        if file.name == "mcp_knowledge_writes.dart":
            edits = text.partition("enum _Edit {")[2].partition(";")[0]
            names.update("tentura_" + s for s in re.findall(r"\w+\(\s*'(\w+)'", edits))
        require(not names - tools, f"{file.name}: uncovered MCP operations {names - tools}")
    actual = references(root)
    for path in sorted((actual.keys() | reviewed.keys()) - historical):
        require(
            len(actual[path]) == reviewed.get(path),
            f"{path}: unreviewed legacy references ({len(actual[path])} vs {reviewed.get(path)})",
        )


def check_operations(root, manifest, owners):
    directory = root / CONTRACT
    paths = {str(p.relative_to(directory)) for p in (directory / "operations").rglob("*.json")}
    fields = {
        s.lower() for s in re.findall(r"^  (\w+)\s*[:(]", (root / SCHEMA).read_text(), re.MULTILINE)
    }
    statuses, advertised = {}, set()
    helper = (
        root / "packages/server/test/statement_search/statement_contract_fixture.dart"
    ).read_text()
    replay_names = dict(re.findall(r"const (\w+Replay) =\s*'([^']+)';", helper))
    # A working-tree amendment needs a new version, not just a recomputed hash.
    # The initial publication and exported source snapshots have no prior manifest.
    prior = {}
    if (root / ".git").exists():
        previous = subprocess.run(
            ["git", "show", f"HEAD:{CONTRACT}/operations.json"],
            check=False,
            cwd=root,
            capture_output=True,
            text=True,
        )
        if previous.returncode == 0:
            prior = {r["name"]: r for r in json.loads(previous.stdout)["fixtures"]}
    for entry in manifest["fixtures"]:
        name, file = entry["name"], entry["file"]
        label = f"{file} ({name})"
        require(file in paths, label)
        paths.remove(file)
        path = local(directory, file)
        require(digest(path) == entry["sha256"], f"{label}: unreviewed digest")
        fixture = json.loads(path.read_text())
        versioned(fixture, owners, label)
        require(
            fixture["name"] == name
            and fixture["version"] == entry["version"]
            and fixture["request"]
            and fixture["responseShape"],
            label,
        )
        if name in prior and prior[name]["sha256"] != entry["sha256"]:
            require(
                entry["version"] > prior[name]["version"], f"{label}: increment reviewed version"
            )
        replay = local(root, entry["replayTest"]).read_text()
        statuses[name] = fixture["status"]
        if fixture["status"] == "planned":
            require(name.lower() not in fields, f"{label}: already in schema")
            key = "discoveryReplay"
        else:
            require(fixture["status"] == "current", label)
            binding = re.search(rf"'{re.escape(name)}': (\w+Replay),", helper)
            require(binding, f"{label}: missing transport replay")
            key = binding[1]
        require(
            entry["replayName"] == replay_names.get(key)
            and re.search(rf"\breplay\(\s*{key},", replay),
            f"{label}: replay {entry['replayName']}",
        )
        if name == "tools/list":
            for revision in fixture["responseShape"].values():
                advertised.update(revision["tools"])
    require(not paths, f"unreviewed fixtures: {paths}")
    planned = {name for name, status in statuses.items() if status == "planned"}
    require(not planned & advertised, f"planned operations: {planned}")
    return statuses, advertised


def check_examples(contracts, policy, owners, statuses):
    require(
        contracts["generateFromUnreviewedPrompts"] is False
        and "no code may be generated from unreviewed prompts"
        in contracts["generationPolicy"].lower(),
        "generationPolicy",
    )
    for key in ["operations", "ids", "pagination", "errors", "activity", "model", "rollout"]:
        record = contracts["examples"].get(key, {})
        versioned(record, owners, f"examples.{key}")
        require(record.get("example"), f"examples.{key}")
    # The example names a recorded operation and agrees with its status.
    operation = contracts["examples"]["operations"]["example"]
    require(operation["status"] == statuses.get(operation["name"]), "examples.operations")
    for key in [
        "pilotAccounts",
        "pilotStatements",
        "authorLimit",
        "pairLimit",
        "cooldown",
        "pendingExpiry",
        "undo",
        "reportRetention",
        "returnNoteRetention",
        "keywordP95",
        "hybridP95",
        "encoderRss",
        "usefulTopThree",
        "sqlBudget",
        "moderationOwner",
    ]:
        entry = policy.get(key, {})
        require(
            entry.get("status") == "proposed"
            and entry.get("review") == "owner review required before release",
            f"policy.{key}",
        )
        if key == "moderationOwner":
            require(isinstance(entry.get("role"), str) and entry["role"].strip(), key)
        else:
            require(
                type(entry.get("value")) in (int, float)
                and isinstance(entry.get("unit"), str)
                and entry["unit"].strip(),
                key,
            )
    submission = contracts["submission"]
    versioned(submission, owners, "submission")
    baseline = {"errorCode": None, **submission["baseline"]}
    require(
        baseline["receipt"]
        and baseline["retry"]
        and baseline["cooldownDays"] == policy["cooldown"]["value"]
        and baseline["expiryDays"] == policy["pendingExpiry"]["value"]
        and submission["decisionExceptions"] == ["intentionalReturnNote"],
        "submission.baseline",
    )
    for case in ["visible", "invisible", "blocked", "silentlyDeclined", "undecided"]:
        require(
            {"errorCode": None, **submission["cases"].get(case, {})} == baseline,
            f"submission.cases.{case}",
        )


def check_rehearsal(root, rehearsal):
    require(
        rehearsal["status"] == "proposed"
        and rehearsal["rowCounts"]
        and all(map(positive, rehearsal["rowCounts"].values())),
        "rehearsal.rowCounts",
    )
    web = rehearsal["webBuild"]
    require(
        {"clientVersion", "sourceCommit", "sha256", "sizeBytes", "location"} <= web.keys(),
        "webBuild",
    )
    if web["status"] == "unavailable":
        print("webBuild: unavailable (operator input outstanding)")
        return
    require(web["status"] == "supplied" and positive(web["sizeBytes"]), "webBuild.sizeBytes")
    require(
        re.fullmatch(r"\d+\.\d+\.\d+(?:\+\d+)?", web["clientVersion"]), "webBuild.clientVersion"
    )
    require(re.fullmatch("[0-9a-f]{9,40}", web["sourceCommit"]), "webBuild.sourceCommit")
    require(re.fullmatch("[0-9a-f]{64}", web["sha256"]), "webBuild.sha256")
    location = web["location"]
    require(
        re.match(r"^(s3|gs|https)://[^/]+/.+", location)
        or (Path(location).is_absolute() and not Path(location).resolve().is_relative_to(root)),
        "webBuild.location must be external",
    )


def check(root):
    def read(name):
        return json.loads((root / CONTRACT / f"{name}.json").read_text())

    plan = (root / PLANS / "capability-alloy.md").read_text()
    owners = set(re.findall(r"^### ([A-Z]\d\d) ·", plan, re.MULTILINE))
    inventory = read("inventory")
    require(positive(inventory["version"]), "inventory.version")
    check_rehearsal(root, read("rehearsal"))
    historical = check_baselines(root, read("baselines"))
    check_links(root, inventory, owners, plan)
    statuses, advertised = check_operations(root, read("operations"), owners)
    check_examples(read("contracts"), read("policy"), owners, statuses)
    check_sources(root, inventory["rows"], owners, historical, advertised)
    print(
        f"Inventory: {len(inventory['rows'])} rows, {len(owners)} owners, {len(advertised)} tools"
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path.cwd())
    try:
        check(parser.parse_args().root.resolve())
    except (ValueError, KeyError, TypeError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Invalid statement inventory: {error}")
