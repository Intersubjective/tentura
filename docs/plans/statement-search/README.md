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

## Evaluate relevance

`relevance.sh` compares keyword search (the baseline), search by meaning and
their fusion with the production ranking, on one fixed set of visible texts. It
needs the mounted model of [model/README.md](model/README.md) and no network.
Its suite also needs `bwrap` and PostgreSQL.

```sh
export TENTURA_ENCODER_DIR="$PWD/packages/server/models/encoder"
scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/relevance.sh
scripts/run_tests.sh server-files test/statement_search/v03_relevance_test.dart
```

Exit codes: 0 passed, 1 mismatch or bad data, 3 unavailable prerequisite (not a
pass). `relevance/fixtures.json` is synthetic, with recorded rows of the
PostgreSQL matcher and expected lists; `relevance/reference.json` has the
vectors and means. Their figures show that the harness works, not how good
search is. Record memory and p95 by hand on the reference host with
`reference_scorecard.sh`. They decide nothing here.

### Consented corpus

The header of `packages/server/test/statement_search/relevance_fixture.dart`
describes the corpus and every output file. Keep the corpus and the output
**outside Git**, readable only by you or the evaluators' group. The script
refuses a corpus inside a worktree, readable by other users, without a consent
record or expiry date, past that date, or with a question that is also in its
calibration set or in `model/background.json`.

1. Run with `--corpus FILE --out DIR`. Give the judges `sheet.json` only: it has
   the texts under opaque IDs, not the method or rank. `report.json` and
   `scores.json` have no content or source IDs. The ranks in `scores.json` and
   k give the fused scores.
2. Run again with `--judgments FILE`, one judgment for each candidate on the
   sheet. The run passes when the share of answerable questions with a useful
   result in the fused top three reaches `usefulTopThree` of `policy.json`.
   Questions without any useful candidate are coverage gaps, shown separately.
3. Choose settings such as k on the calibration set only. After any change of
   settings, model or corpus, `--corpus FILE --result report.json` says
   `needs rerun`. Rerun before signoff, which belongs to the release.
4. The operator deletes the corpus, the sheets and the judgments on the agreed
   expiry date. The script refuses an expired corpus but does not delete it.

Only a judged corpus with source `pilot` counts as pilot evidence. Until then
every report says that the gate is outstanding.
