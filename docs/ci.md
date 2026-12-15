# CI coverage

## Required Pipeline security and visibility suites

The full PostgreSQL matrix in the required Pipeline runs these MeritRank (`mr`)
checks even though the ordinary PostgreSQL shards exclude the `mr` tag:

- `test/perf/attention_feed_visibility_equivalence_pg_test.dart`
- `test/data/repository/constellation_field_first_seen_owner_scope_pg_test.dart`
- `test/data/repository/constellation_field_deferred_sightings_pg_test.dart`

Paths are relative to `packages/server`.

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
