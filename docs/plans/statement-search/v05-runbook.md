# Statements — coordinated release runbook

**Operator checklist, not deployment authority.** Use one maintenance window
and one server/web batch. The [rehearsal record](v05-evidence.md) is not a
release approval. The 2026-12-23 amendment removes old-client/fixture replay;
it does not remove the minimum-version gate. No legacy fallback or dual writes.

The last schema with legacy data is `m0439` (Dashboard read operations).
Statements retires the legacy schema in `m0440`, after `m0438` and `m0439`.

## Offline rehearsal

Use a trusted Linux host, the workspace SDKs and generated code, local Docker
socket, the **local** `postgres` container published on loopback 5432, pgmer2,
a quiescent `tentura_devcopy` snapshot with its Hasura catalog, cached
Hasura v2.51.11, `jq`, `curl`, Python, OpenSSL and GNU utilities. Budget disk for three copies and protected
scratch space for a custom-format dump. Do not aim this at a live stack.
The snapshot is only a CREATE DATABASE template. If busy, stop here; do not
terminate sessions. Do not enable shell tracing. Do not publish dumps, logs,
user IDs or query results. The only output to retain is aggregate evidence.

From the repo root, serially (use `scripts/test_job.sh start -- …` and
`wait` for long jobs):

```sh
nice -n 10 scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/rehearsal.sh
nice -n 10 scripts/run_tests.sh server-files test/statement_search/v05_rehearsal_pg_test.dart
```

`V05_FLOOR` defaults to the current pubspec version without build metadata.
To simulate a planned batch set it to `X.Y.Z`; a different nonempty
`MIN_CLIENT_VERSION` aborts before creation. This only tests the scratch
process. Never use a rehearsal override to waive the release check below.

The script creates fresh databases with no consumers, verifies the archive
identity, compares all non-system table counts and viewer access, runs the
registry and resumable lexical backfill on empty and populated databases,
checks zero statement conversion, restores the old schema separately and
checks Hasura table permissions with isolated metadata. It never serves the
snapshot through the app. Score inputs for the access comparison are empty
on both sides; do not publish copied identities to a shared ranker. Run the
focused suite separately on synthetic accounts for real GraphQL and MCP
reads, review, loss of eligibility, removal, Field and Forward with search by
meaning disabled and with deterministic vectors. This does **not** certify
native inference. A failed stage or zero executed tests blocks sign-off.
After interruption verify cleanup of this run's databases, metadata container
and private scratch directory by exact identity; never wildcard-drop objects.

### Native smoke and timing (synthetic data only)

Use a provisioned CPU host with the locked Rust dependencies cached. Point
`ORT_DYLIB_PATH` at the pinned local CPU runtime and `TENTURA_ENCODER_DIR` at
the read-only bundle including `bundle.json`. No fetching, publishing or
changing model versions. With the same local-only Docker and test environment:

```sh
export CARGO_NET_OFFLINE=true ORT_DISABLE_TELEMETRY=1
for probe in model_manifest reference_scorecard isolate release_latency; do
  set --
  if [ "$probe" = model_manifest ]; then set -- --verify-bundle; fi
  nice -n 10 scripts/run_with_test_cleanup.sh -- bash "scripts/statement_search/$probe.sh" "$@" || exit 1
done
TENTURA_TEST_LANE=cpu nice -n 10 scripts/run_tests.sh timing-sweep
```

The `isolate` probe starts the compiled server without a bundle, then with
it. Keep synthetic encoder figures separate from measured Field latency;
repeat measurements on an idle host. A missing asset, skipped suite or
unapproved distribution is not an enabled-release pass.

## Before scheduling downtime

- Freeze and review the exact candidate (including migration order, X07,
  current generated schemas, inventory, V01, V02 and MCP parity). Obtain an
  independent review and sign-off on copy, legal, limits, retention, privacy,
  EN/RU compact and wide flows and the consented multilingual relevance pilot.
- Require fresh server/client gates and affected runs, localization,
  server-regression, serial MR, client-all, timing-sweep and full CI including
  Postgres. Run browser journeys at the sizes in [the evidence](v05-evidence.md)
  on an isolated local stack; if `ss -tln` shows :2080 occupied, stop, do not
  reuse or kill it. Check simultaneous author/subject/viewer sessions,
  invalidation without reload, reconnect and conflicting edits. Resolve all
  failures and rerun. Missing assets or unexecuted tests are not passes.
- Verify licensed offline distribution, pinned manifest, runtime ABI and
  reference scorecard, AOT latency, crash fallback and rollback with the
  previous bundle/index. Run the native release probes on a provisioned idle
  host; never download at application startup. Retain old and new artifacts.
- At push time bump once with `scripts/bump_client_version.sh`. Set
  `kDefaultMinClientVersion` in `packages/server/lib/env.dart` to **that exact
  new client version**. Inspect the resolved environment of every replica:
  remove `MIN_CLIENT_VERSION` or set it to that same value. Check the actual
  startup minimum, not only the checked-in default. A lower value can admit
  incompatible clients; a higher one can lock out this batch. Stop on mismatch.
  Verify the built web version/cache stamp with
  `dart run tool/verify_web_version_consistency.dart build/web` in the client
  package after the normal web post-build pipeline. Run
  `scripts/prepush_ci_check.sh` on the push branch. Only the release operator
  may authorize a push or deploy.

## Cutover — stop at the first discrepancy

1. Record target cluster/database identity, migration head, image and web
   digests, config, metadata, model manifest and index generation. Stage the
   new immutable bundle outside the web root and verify sizes and SHA-256.
2. Close ingress and writes; drain in-flight transactions, stop subscriptions,
   workers, schedulers and all old writers. Take a final restricted backup;
   verify archive database, schema, timestamp, checksum, per-table counts and
   a full restore on an empty isolated target before continuing. Record the
   recovery point, access owner and expiry per retention policy.
3. Run forward migrations once. Check retained counts (including accounts,
   trust, notes, personal tags, discussions, offers, Posts and Requests),
   explain every delta, verify retired objects absent and zero migrated
   statements. Start the new API privately for remote-schema introspection,
   apply **full** Hasura metadata, require zero inconsistencies and probe anon
   and ordinary-user permissions. No direct statement or index access.
4. Install matching client and server, invalidate stale client state, check
   the effective floor and versioned assets. When enabled mount the verified
   directory read-only at `/models/encoder` (UID 33); verify digest and health.
   When disabled omit the mount. Resume lexical backfill, then stage and
   monitor resumable Request/Post indexing. Require literal results while
   vectors are unavailable and only compatible active-generation results
   when ready. Check queue depth, retries, errors and latency.
5. With controlled accounts smoke-test author → review → approve → profile,
   Field and Forward; deny before approval, after block and after removal
   including counts, pagination, delivery and reconnect. Verify unrelated
   data and permissions. Only after explicit sign-off restart current jobs,
   reopen ingress and record the first accepted write. Monitor regressions;
   never start retired jobs. Expire the backup on schedule.

## Recovery boundary

**Before admitting new writes:** keep maintenance active, stop new workers,
restore the verified backup to an empty target, recheck counts and access,
pair it with the recorded old server, web, config/floor, metadata, bundle and
index. Smoke the restored set before switching traffic. Never down-migrate X07.

**After accepting writes:** do not restore over them. Disable semantic search,
keep keyword search where safe, isolate affected reads/writes, preserve the
write history, repair forward, rebuild derived indexes and repeat permission
and multi-account checks before re-enabling. Escalate any disclosure or data
loss immediately; keep traffic closed if safe service cannot be established.
