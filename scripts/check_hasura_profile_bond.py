"""Verify the active Request bond on the local Hasura profile read path."""

import json
from pathlib import Path
import subprocess
import urllib.request


FIXTURE_SQL = """
WITH bonded_pairs AS MATERIALIZED (
  SELECT DISTINCT a.user_id AS viewer, b.user_id AS bonded
  FROM public.beacon_member a
  JOIN public.beacon_member b
    ON a.beacon_id = b.beacon_id AND a.user_id <> b.user_id
  JOIN public.beacon r ON a.beacon_id = r.id
  WHERE r.kind = 0 AND r.status IN (0, 5, 7, 8)
    AND public.person_bond(a.user_id, b.user_id)
  ORDER BY viewer, bonded LIMIT 8
)
SELECT p.viewer, p.bonded, unrelated.id
FROM bonded_pairs p
CROSS JOIN LATERAL (
  SELECT u.id FROM public."user" u
  WHERE u.id <> p.viewer
    AND NOT public.person_bond(p.viewer, u.id)
    AND NOT public.block_hides(p.viewer, u.id)
  ORDER BY u.created_at DESC LIMIT 1
) unrelated
"""

BOND_QUERY = """
query BondRead($ids: [String!]!) {
  user(where: {id: {_in: $ids}}) { id shares_active_context }
}
"""


def main():
    root = Path(__file__).resolve().parent.parent
    metadata = json.loads((root / "hasura/metadata.json").read_text())["metadata"]
    sources = [
        (source["name"], {
            entry["role"]
            for entry in table.get("select_permissions", [])
            if "shares_active_context" in entry["permission"].get("computed_fields", [])
        })
        for source in metadata["sources"]
        for table in source["tables"]
        if table.get("table") == {"schema": "public", "name": "user"}
        and any(
            field["name"] == "shares_active_context"
            for field in table.get("computed_fields", [])
        )
    ]
    assert len(sources) == 1 and sources[0][1], (
        "Expected one source and at least one role exposing the bond field"
    )
    source, roles = sources[0]

    secret = subprocess.check_output(
        ["docker", "compose", "exec", "-T", "hasura", "printenv", "HASURA_GRAPHQL_ADMIN_SECRET"],
        cwd=root,
        text=True,
        timeout=15,
    ).strip()
    assert secret, "Local Hasura admin secret is unavailable"

    def post(path, payload, session=None):
        headers = {
            "Content-Type": "application/json",
            "X-Hasura-Admin-Secret": secret,
            **(session or {}),
        }
        request = urllib.request.Request(
            "http://127.0.0.1:8080" + path,
            data=json.dumps(payload).encode(),
            headers=headers,
        )
        with urllib.request.urlopen(request, timeout=20) as response:
            return json.load(response)

    sql_result = post("/v2/query", {
        "type": "run_sql",
        "args": {"source": source, "sql": FIXTURE_SQL, "read_only": True},
    })
    fixtures = sql_result["result"][1:]
    assert fixtures, "The local stack has no viewer with a bonded and an unrelated profile"

    for role in sorted(roles):
        for viewer, bonded, unrelated in fixtures:
            expected = {bonded: True, unrelated: False}
            result = post(
                "/v1/graphql",
                {"query": BOND_QUERY, "variables": {"ids": list(expected)}},
                {"X-Hasura-Role": role, "X-Hasura-User-Id": viewer},
            )
            assert not result.get("errors"), f"Hasura rejected the bond query for role {role}"
            rows = {row["id"]: row["shares_active_context"] for row in result["data"]["user"]}
            if rows.keys() == expected.keys():
                assert rows == expected, f"Hasura bond values disagreed with PostgreSQL for role {role}"
                break
        else:
            raise SystemExit(f"Local fixtures did not expose both profiles to role {role}")

    print("Hasura returned the expected bonded and unrelated values under each configured profile select role.")


if __name__ == "__main__":
    main()
