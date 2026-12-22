# Statement search handoff

Start with the [product contract](../capability-statement-search.md),
[packet index](../capability-alloy.md#dependency-map) and [gallery](../capability-ui.md).
`inventory.json` maps packet keys to local contract sections and planned test
entrypoints. The owning packet supplies its test and expands its minimal examples.
`revalidation` records the gallery comparison and `panels` the current source links.

## Review a change

Run from the root with Python 3 and ripgrep:

```sh
python3 scripts/statement_search/check_inventory.py
scripts/run_tests.sh server-files test/statement_search/a01_inventory_test.dart test/statement_search/a01_contract_pg_test.dart
scripts/run_tests.sh server-files test/statement_search/a01_toolchain_canary_test.dart
```

* A row owns the **legacy use** in the file, not the entire class, test or API.
  For example, remove the needs arguments, not Request creation. `hits` counts
  source matches; `operations` identifies the affected documents or fields.
  Check additions and removals against the owning surface before adjusting counts.
  Preserve ordinary notes, personal tags, room permissions and historical migrations.
  `baselines.json` fixes the historical registry prefix and MCP coverage digest.
  Later migrations are scanned. Refresh MCP evidence with each reviewed change.
* `contracts.json` describes proposed shapes, not live permissions. No code may
  be generated from unreviewed prompts. No old labels become statements.
  Check mutual visibility and blocks for subject/author and viewer/both before
  ranking, counting, paging or delivering. Never log query or statement content.
* Review the actual fixture diff, increment its version and update the matching
  `operations.json` version and SHA-256 of the file bytes. Never refresh hashes
  just to clear a mismatch. Require the named live replay (disposable PostgreSQL,
  isolated Hasura and MCP). The listing freezes each descriptor as SHA-256 of
  compact UTF-8 JSON with sorted object keys, preserving array order. Planned
  operations have absence checks only until their owner adds live replay.
* `policy.json` contains proposals, not measurements or release approval. V03
  and V06 measure against them. `rehearsal.json` is the proposed V05 dataset;
  the operator must supply the original web build **outside Git**. Set status
  to `supplied` with client version, source commit, lowercase SHA-256 of the
  archive, byte size and external location. Metadata validation does not prove
  the build runs. An unavailable build leaves the rehearsal gate outstanding.
