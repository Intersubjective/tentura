# CI coverage

## Required Pipeline security and visibility suites

The full PostgreSQL matrix in the required Pipeline runs these MeritRank (`mr`)
checks even though the ordinary PostgreSQL shards exclude the `mr` tag:

- `test/perf/attention_feed_visibility_equivalence_pg_test.dart`
- `test/data/repository/constellation_field_first_seen_owner_scope_pg_test.dart`
- `test/data/repository/constellation_field_deferred_sightings_pg_test.dart`

Paths are relative to `packages/server`.

## Native statement encoder

Pipeline runs locked, model-free Cargo tests on selected pushes and PRs,
including forks. For a reviewed integration ref, dispatch **Native validation**
instead of Pipeline: it cannot publish or deploy. The trusted job is skipped
unless the owner repository sets `NATIVE_ENCODER_ENABLED=true`.

Restrict the `statement-encoder` runner group to that workflow and reviewed
refs. Provision Linux x86-64, Rust with locked dependencies cached, Python 3,
jq, `ORT_DYLIB_PATH` pointing to the pinned CPU library, and Docker with the
`Dockerfile.runtime` base already present, and for the runtime gate the
Flutter SDK, cc and the Postgres and MeritRank images of the `pg` shards,
reachable as in local development. Set `TENTURA_ENCODER_DIR` on the
runner to the [read-only bundle](plans/statement-search/model/README.md)
outside the checkout. The job neither downloads nor caches the bundle.
Missing prerequisites fail an enabled run. Locally, use the same environment:

```sh
scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/native_encoder.sh
scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/native_linkage.sh
```

`scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/reference_scorecard.sh`
additionally ranks the encoded reference examples with the production policy
and prints memory, latency and queue figures beside `policy.json`. Run it by
hand: a miss is reported, but only parity, ranking and bad-vector rejection
decide the exit code (0 passed, 1 failed, 3 unavailable).

The server image ships the library, never the model. A change to its sources,
lockfile or `model/manifest.json` (`NATIVE_LIBRARY_INPUTS` in
`scripts/ci_changes.py`) rebuilds and deploys that image. To build the runtime
image locally and check its layers, symbols, and the server with search by
meaning off and on (exit codes as above; nothing is pushed), run:

```sh
TENTURA_ENCODER_DIR=<bundle> scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/runtime_image.sh
```

The runtime gate runs that image check and the compiled server on a disposable
database: with search by meaning off, after crashes of its encoder, after a
rollback of the model, and with an encoder that is held past the deadline or
has another ABI version. It first checks the bundle against
`model/manifest.json` and prints the manifest's digest as `model_sha256`:

```sh
TENTURA_ENCODER_DIR=<bundle> scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/runtime_ci.sh
```

Exit codes: 0 all checks passed, 1 a check failed, 3 unavailable, as without a
bundle. Native validation runs it on the trusted runner. On selected pushes
and PRs, Pipeline runs the part that needs no model:

```sh
scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/runtime_ci.sh --model-free
```

No gate has a limit on latency. For release evidence, measure Field search with
the model on an idle machine:

```sh
TENTURA_ENCODER_DIR=<bundle> scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/release_latency.sh
```

The manifest's `distributionApproved` is still false: passing these checks does
not approve distribution of the model.

## MCP parity audit

The `mcp-parity` job in the required Pipeline runs on every push and pull request,
whatever paths changed, and `PR checks` waits for it. It starts Postgres, runs the
migrations, then runs `dart tool/check_mcp_coverage.dart` from `packages/server`
with the live production tools/list probe. A non-zero exit fails the job. It then
runs `! dart tool/check_mcp_coverage.dart --manifest=tool/mcp_coverage/negative_manifest.json`,
so the job also fails if the audit ever accepts the committed negative fixture.
Locally: `scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart'`.

A new row in `docs/plans/mcp-coverage.json` needs evidence: a `testPath` that exists
in the checkout, or a non-empty `reviewedReason`. An `excluded` row needs a specific
`exclusionReason`.

A tool that disappears from tools/list fails the audit even if its row is gone too.
To remove one on purpose, add a reviewed removal to the manifest's `removals` list,
`{"tool": "<name>", "reviewedReason": "<why>"}`, then refresh the snapshot.

The legacy schemas (protocol 2025-11-25) are frozen in
`docs/plans/mcp-legacy-schemas.json`. After a reviewed schema change, refresh it with
`scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart --write-schema-snapshot'`,
and record a `legacyCalls` entry for any new tool. Details:
[`docs/plans/mcp-coverage.md`](plans/mcp-coverage.md), "Parity in CI".

To check whether a refresh would change the working-copy snapshot, run from the repo root:

```bash
scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart --check-schema-snapshot'
```

This runs the live audit and compares the refresh output with the file on disk
without writing it. Uncommitted snapshot edits are fine if they match the refresh;
no Git diff is needed.

## Daily audit

[`.github/workflows/ci-audit.yml`](../.github/workflows/ci-audit.yml) runs daily at
03:15 UTC and can also be dispatched manually. It tests `main`: server `mr` tests
run serially, excluding `perf` and `load`, and client `pg` tests run against a live
PostgreSQL instance. A third job, `timing-sweep`, runs every test tagged `timing`
(wall-clock bounds, real sleeps, latency budgets; server suites including `mr`,
then client on the VM, then browser-only client suites in Chrome) serially with
`-j 1` on its own runner. Bead gates never run those tests
(`docs/testing-resource-profile.md`, "Timing-sensitive tests"); the Pipeline still
runs them in its usual jobs. The audit does not replace the required Pipeline checks above.

The run summary records each suite's result and checkout SHA. On failure the audit
opens or comments on one `ci-audit` issue per UTC day, reusing even a closed issue
with that day's date in its title.

After merging changes to the audit, run `python3 scripts/test_ci_audit_workflow.py --live`
from the repository root with an authenticated `gh` CLI. It dispatches `main` and
checks for test progress in both jobs; follow its prompts to confirm database-backed
execution and the checkout SHA in the rendered run summary.
