# Local test runs: resource profile and policy

How local and agent (Alloy, Claude, Cursor) test runs are balanced on the dev
machine: fast enough to iterate, without overlapping runs exhausting RAM or
breaking each other. CI is unaffected (ephemeral runners, its own selection).

## Rules

1. **Run tests through `scripts/run_tests.sh <profile>`** (or, for anything it
   does not cover, `scripts/run_with_test_cleanup.sh`). Never a bare
   `dart test` / `flutter test`, and never a whole package without a tag
   filter: an untagged `dart test` in `packages/server` mixes `mr`, `perf` and
   ordinary suites at `-j 8`, which is how timing-sensitive tests fail.
2. **One wrapped run per resource lane, machine-wide.** A second run in the
   same lane waits on its `flock` and logs the lock and holder. The lock
   directory uses `XDG_CACHE_HOME` when set. Nested wraps inherit the lock.
   Untyped commands take both locks together and hold neither while either is
   busy (`--lock-wait` limits the whole wait), so single-lane runs may overtake
   them.
   Reserve `--no-lock` / `TENTURA_TEST_LOCK=off` for isolated runs.

   | Lane | Default lock path | Profiles |
   |---|---|---|
   | shared-instance | `~/.cache/tentura-tests-shared-instance.lock` | `server-pg`, `server-mr`, multi-connection, perf, load, rss-isolated |
   | CPU | `~/.cache/tentura-tests-cpu.lock` | PostgreSQL-free `client-all`, `client-files`, and `client-affected` work, plus `server-unit` and `client-gates` |

   Client files with `pg`-tagged tests need both locks. Generated CI bundles
   also take both because they can import tagged suites. `client-files`
   keeps the whole selected VM batch together when it contains any of these
   files, so filters and shard options keep their original selection. The
   localization cleanup audit cold-links the client with the Dart analyzer;
   run it alone before the parallel VM batch in local runs without explicit
   Flutter options, keeping its normal timeout and checks.
3. **Tiered verification** (Alloy and by hand):

   | When | Server | Client |
   |---|---|---|
   | every iteration | `server-files <the bead's tests>` | `client-files <paths>` |
   | once before landing (the Alloy landing gate) | `server-gates` + `server-unit` + `server-affected` | `client-gates` + `client-affected` |
   | ship beads and CI | `server-regression` | `client-gates` + `client-all` |
   | never in a routine run | `perf`, `load` suites (manual, idle machine) | `bench` with `TENTURA_ENFORCE_BENCH_BUDGET=1` |

   `server-regression` = `server-gates` + `server-unit` + `server-pg`, plus
   `server-mr` only when the change touches Field / visibility / trust /
   MeritRank code or a migration. `*-affected` selects every test the change
   reaches (`scripts/affected_tests.py`: transitive imports, ARB keys, GraphQL
   operations, source-reading tests, migrations → the pg tests that reach the
   SQL objects they touch, shared test configs → whole package), so a full suite
   before landing adds nothing for one change. A rerun on the same `HEAD` after
   a green `*-affected` run selects only what changed since that run (the stamp
   lives in the worktree's git dir; `AFFECTED_FULL=1` selects everything again).
   The Alloy landing gate splits `server-affected` in two checks: `server-fast`
   (non-pg architecture and release configuration tests, about 2.5 min) runs
   first and fails a broken architecture rule before the Postgres suites, then
   `server-affected-db` runs the `server-affected` selection without exactly
   those files (its own green stamp). Together they run every file
   `server-affected` selects. Both fail when test discovery fails (never
   "nothing to run"), and a chunk that times out or is killed makes the run
   exit 124 with an `INCOMPLETE:` line, not 1: some of its tests never ran.
   `server-affected`, `server-unit` and `client-affected` retry only the
   failing test files once, after all initial batches finish. If they all
   pass on retry, the gate passes. The original Dart or Flutter failure lines
   stay in the output, followed by `[run-tests] flaky (passed on retry): <file>`
   for each recovered file (package-relative path). A repeat failure keeps
   the gate red. Timeouts and failures that name no test file fail the gate
   without a retry.
4. **Test temp files stay in RAM, never on disk.** Every test file compiles to
   a full kernel: client ~184 MB (deleted right after its test, so a full
   client run peaks at about -j × 184 MB but writes ~220 GB in total), server
   ~20-25 MB (kept by `dart test` until the call exits). With `TMPDIR` unset
   the wrapper uses `$XDG_RUNTIME_DIR/tentura-test-tmp` (per-user tmpfs, no
   usrquota), then `/tmp`, whichever has `TENTURA_TEST_TMP_MIN_MB` (3072)
   free, and refuses to start rather than use disk. `run_tests.sh` runs big
   server file lists in chunks of `TENTURA_TEST_CHUNK` (80) files, so one
   `dart test` call holds ~2 GB of kernels instead of 15-20 GB.
   On a host smaller than the measured one, `TENTURA_TEST_MAX_JOBS=N` lowers
   every computed `-j` to at most N.

## Profiles

| Profile | What | -j |
|---|---|---|
| `server-files <files>` | named server suites; `mr` files split into their own `-j 1` run | ≤ 8 |
| `server-affected` | server tests that the files changed vs `HEAD` reach through imports, with fallbacks for non-Dart inputs (`scripts/affected_tests.py`) | ≤ 8 unit, ≤ 6 pg, ≤ 3 multi-connection, 1 mr or RSS-isolated |
| `server-unit` | `-x 'pg \|\| toolchain \|\| timing'` | ≤ 8 |
| `server-pg` | `--tags pg -x 'mr \|\| perf \|\| load \|\| timing'`, only files carrying `pg` | ≤ 6 |
| `server-mr` | `--tags mr -x 'perf \|\| load \|\| timing' -j 1`, only files carrying `mr` | 1 |
| `server-gates` | `check-analyze-baseline.sh` + `check-custom-lints.sh` (what the `toolchain` tests re-run) | — |
| `server-regression` | gates + unit + pg (+ mr when relevant) | — |
| `client-files`, `client-affected`, `client-all`, `client-gates` | same idea for `packages/client` (`-x timing`, merged with the caller's exclusions) | ≤ 8 |
| `timing-sweep [paths]` | only the `timing`-tagged tests: server (`--tags timing -x 'perf \|\| load'`, Postgres and MeritRank required), then client on the VM, then browser-only client suites in Chrome; exclusive lane | 1 |

`-j` = clamp(memory headroom / budget, 1, cap); budgets 1.0–1.5 GB per suite.
Headroom starts at host `MemAvailable`. On cgroup v2, each finite `memory.high`
or `memory.max` bounds it by that cgroup's remaining space above `memory.current`,
including limits on parent slices shared by both lanes. The calculation counts
all charged pages, including file cache: reclaiming cache that is still in use
can stall both lanes. The runner logs host `MemAvailable`, any smaller cgroup
headroom, and the job count for each batch. An explicit `-j` still overrides
automatic sizing; `server-mr` uses one job.
Tag runs pass only the files that carry the tag (`scripts/ci_select_tests.py`):
`dart test --tags X` otherwise loads and compiles every suite to find them.

## Timing-sensitive tests

Owner rule (2026-12-15): ordinary beads never run a test whose verdict
depends on wall-clock time. That covers latency and admission-time
assertions, elapsed-time upper or lower bounds on a real `Stopwatch` /
`DateTime.now()`, real sleeps that order concurrent work or assert that
something has not happened yet, and frame or perf budgets. Machine load alone
turns these red, and a landing gate runs many suites at once.

- **Prefer determinism.** Replace the real clock with fake time
  (`fake_async`, `tester.pump`, an injected clock or timer factory), wait for
  an observable state instead of sleeping (for example a `pg_locks` poll), or
  bracket a "now" between two reads of the same clock. Tag only what cannot be
  fixed cheaply.
- **Tag.** `timing` is declared in both `dart_test.yaml` files. Tag the
  narrowest scope that keeps deterministic neighbours running: the test
  (`tags: ['timing']`), the group, or the library (`@Tags([..., 'timing'])`)
  when every test in the file depends on time. Keep the other tags (`pg`,
  `mr`, `multi-connection`).
- **Bead gates exclude it.** Every `scripts/run_tests.sh` profile except
  `timing-sweep` passes ONE exclusion selector that ORs `timing` with the
  profile's own exclusions and the caller's `-x` / `--exclude-tags`
  (`-x 'pg || toolchain || timing'`): Flutter keeps only the last
  `--exclude-tags`, so separate flags would let a caller's exclusion replace
  the timing one. Asking a `-files` profile for timing tests is an error in
  every spelling (`--tags`, `--tag`, `-t`, `=`-joined or attached, alone or
  inside a selector; use `timing-sweep <paths>`). Files whose library-level `@Tags` carry
  `timing` are dropped before the runner is called, so a selection made only
  of them runs nothing and passes. The affected profiles, per-file
  `rss-isolated` reruns and the gate retry all go through the same functions;
  `scripts/affected_tests.py` still reports what a change reaches.
- **Direct runs too.** `scripts/run_with_test_cleanup.sh` merges `timing`
  into the exclusion of every test-runner command it runs and refuses a
  timing selection, unless `timing-sweep` launched it
  (`TENTURA_TEST_TIMING_SWEEP=1`). A runner is `dart` / `flutter` by basename
  (any path), after optional global options (`flutter --no-version-check`),
  running `test`, `run test`, `run test:test` or `pub run test` (VM options
  after `run` included: `dart run --enable-asserts test`), optionally after
  `env` with options and assignments (`env PATH=... dart test`).
  Nested runners are covered too: the wrapper puts `scripts/test_runner_shims`
  (`dart`, `flutter`, `env`) first on `PATH`, so `bash -c 'flutter test ...'`,
  `bash -c 'env PATH=... dart test'` and scripts that call a runner get the
  same rewrite. `scripts/composer_autopilot` runs its test gates through the
  `-files` profiles.
- **The boundary.** This is a guard against accidents, not a sandbox:
  accidental and common spellings are refused or rewritten; a deliberately
  crafted command line is out of scope (an absolute SDK path inside a nested
  shell, `env -S`, an alias, a copied binary, a runner started without the
  wrapper, which AGENTS.md forbids). The daily CI audit runs the timing tests
  on its own runner and is the backstop.
- **One parser.** `scripts/test_tags.py` decides which files carry a tag for
  all of the above and for the CI audit: it reads code, not text (comments
  ignored, strings never read as code), and understands typed lists
  (`@Tags(<String>[...])`), several annotations in any order or indentation,
  test-level `tags:` and `part` files. `scripts/test_run_tests_timing.py` runs
  the profiles against a fake runner that applies the selectors the way
  `dart` / `flutter` do and checks which tests actually ran.
- **Empty batches.** A batch a profile selected by itself can lose every test
  to the tag filters (a `mr` file whose only test is `perf`); exit 79 ("No
  tests ran") from such a batch is logged and skipped. A selection the caller
  made by name (`--plain-name` / `-N`, `--name` / `-n`, any spelling) or tag
  (`--tags`, `-t`) must run at least one test over all its batches (chunks,
  the `mr` split): one empty batch is fine when another matched, a selection
  that runs nothing fails, also when every named file was a timing-only suite
  or a named directory holds no suite. Repeated `--plain-name`s are checked
  one by one. Every timing-sweep batch must run something.
- **They run rarely.** `scripts/run_tests.sh timing-sweep [paths]` runs only
  the tagged tests, serially (`-j 1`) in the exclusive lane (no other wrapped
  run at the same time): server first (Postgres and MeritRank required), then
  client suites on the VM, then the client suites whose `@TestOn` selects only
  browsers, with `--platform chrome` (on the VM they would be skipped, not
  run). `scripts/prepush_ci_check.sh` runs it as the `timing-sweep` check
  before each push. In CI the Pipeline jobs keep running the VM ones where
  they ran before (no coverage dropped), and the daily CI audit
  (`ci-audit.yml`, job `timing-sweep`) runs the whole set serially on its own
  runner, `mr`-tagged and browser-only suites included.
- **Not in the sweep: strict budgets and measurements.** The sweep runs
  `constellation_pan_frame_bench_test.dart` (`bench`, `timing`) in its default
  mode: the deterministic no-repaint guard plus the loose frame sanity bound.
  Its strict frame budget (`TENTURA_ENFORCE_BENCH_BUDGET=1`) stays a manual,
  serial measurement on an idle machine: shared runners and a pre-push on a
  busy workstation cannot give stable frame times, so enforcing it there
  would only add noise. `perf` and `load` suites stay out of both sweeps for
  the same reason: they are measurements (recorder, D8 burst) run by hand
  (`dart test --tags perf|load -j 1`), not pass/fail gates.

Known gap: these tests now guard their timing contracts only at pre-push, in
the Pipeline and in the daily audit. A bead that slows a path past such a
budget lands green and is caught at the next push. Browser-only timing suites
run only in the sweep and the audit (the Pipeline has no Chrome run for
them).

## Measurements (2026-10-24, idle, 16 cores / 61 GB, MemAvailable 41 GB)

| Profile | -j | Wall | Tests | Lowest MemAvailable |
|---|---|---|---|---|
| server-unit | 8 | 2.0 min | 3041 | 36.0 GB |
| server-pg | 6 | 9.4 min | 2613 | 37.5 GB |
| server-mr (preselected files) | 1 | 3.7 min | 600 | 39.5 GB |
| client-all | 8 | 9.8 min | 7914 | 34.7 GB |

Before: `dart test --tags mr --exclude-tags load -j 1` took 16–22 min (it
loaded all ~620 suites; it also ran the `perf` suites, which carry `mr`).
Memory was never the limit for a single run; overlapping runs (an Alloy check
plus an agent's own run plus a manual run) and kernels on the RAM tmpfs were.

Known load-sensitive tests (pass alone, can fail when the machine is busy):
`test/perf/*` (budgets), `beacon_readable_ids_parity_pg_test` (5× faster),
`analyzer_issue_budget_toolchain_integration_test` (now excluded from
`server-unit`; `server-gates` covers it).

## Concurrency cap measurement (2026-12-13, bead tentura-af85)

Idle 16-core / 61 GB machine (both Alloy schedulers on this host stopped, the
client lane runs on another host), HEAD `42d1522c8`, `RUN_TESTS_FRESH=1`, three
interleaved runs per cap, `scripts/run_tests.sh -j N <profile>`. Peak is the
largest fall of MemAvailable during the run (it includes tmpfs and the page
cache that tests create). Rule: a cap is raised only when the mean wall time
improves by at least 10 %, the failure set is identical in every run, and the
peak stays under 12 GB.

| Profile | -j | Wall, s (3 runs) | Mean | Peak, GiB | CPU busy | Failures | Decision |
|---|---:|---|---:|---:|---:|---|---|
| server-unit | 8 | 414, 415, 416 | 414.8 | 6.0 | 16 % | none | keep 8 |
| server-unit | 12 | 418, 414, 414 | 415.4 | 5.9 | 17 % | none | no gain (-0.2 %) |
| client-all | 8 | 1506, 1475, 1459 | 1480 | 12.3 | 45 % | 1 (same each run) | keep 8 |
| client-all | 12 | 1405, 1409, 1402 | 1405 | 14.7 | 54 % | 1 (same each run) | -5.0 % and peak above 12 GB |
| server-pg | 6 | 914, 918, 924 | 919 | 9.8 | 36 % | none | keep 6 |
| server-pg | 9 | 855, 852, 877 | 861 | 12.2 | 46 % | none | -6.3 % and peak above 12 GB |
| server-files (`test/api`, 220 files) | 4 | 281, 284, 280 | 281.7 | 5.4 | 23 % | none | |
| server-files (`test/api`, 220 files) | 8 | 257, 247, 248 | 250.7 | 6.6 | 30 % | none | **raise to 8** (-11.0 %) |

Result: only `server-files` changes (cap 4 -> 8); `BUDGET` in
`scripts/run_tests.sh` and `scripts/test_run_tests_concurrency_caps.py` carry
the new value.

What the numbers say:

- `server-unit` is not parallelism-bound: wall time is flat from `-j 8` to
  `-j 12` and the machine is 84 % idle, so the 414 s are one long serial part
  (a nested build or one slow suite), not worker count. The 2026-10-24 figure
  (2.0 min) no longer holds: the suite is about 3.4 times slower since then.
- `client-all` is memory-bound at the current cap: 12.3 GiB peak at `-j 8`
  already, 14.7 GiB at `-j 12` for a 5 % gain. It also takes 24.7 min now
  against 9.8 min in October.
- Raw runs and logs: `manager-ctl/evidence/af85/` (outside the repo).
- One test fails in every `client-all` run at both caps, so it is not a
  concurrency effect: `test/app/di/posts_dependency_codegen_test.dart` runs
  `build_runner build --only-check`, which exits 1 when the checkout's
  generated state is stale ("wrote 3384 outputs"). Filed as a separate bead.

## Multi-connection group measurement (2026-12-15)

The `server-affected` / `server-affected-db` multi-connection group (files
tagged `multi-connection`, without `mr` and `rss-isolated`) ran at `-j 1`.
Same machine and rule as above (median instead of mean; no
`too many connections`, and the PostgreSQL lock-timeout / deadlock lines must
match `-j 1`). HEAD `c4cf15225`, Alloy stopped, MemAvailable about 24 GB at
the start. Each run was `scripts/run_tests.sh -j N server-files <group files>`
(the gate's exact `dart test -j N -x perf -x load` command), interleaved, in an
`alloy.slice` scope. Selections: the multi-connection files of
`tentura-7hjc.52` (`639154660`, touches `lib/api/root_router.dart`; 440
affected files, 64 in the group, 920 tests), of `tentura-7hjc.79`
(`8efba2081`, 4 files, 78 tests), and every multi-connection file (88, a
whole-package selection). Peak = largest fall of MemAvailable / scope
`memory.peak`.

| Selection | -j | Wall, s | Median | Peak, GiB | CPU busy | PG clients | Failures | Decision |
|---|---:|---|---:|---:|---:|---:|---|---|
| 7hjc.52 (64 files) | 1 | 494.9, 493.1, 491.9 | 493.1 | 4.6 / 3.9 | 16 % | 13 | none | |
| 7hjc.52 (64 files) | 2 | 260.8, 261.8, 267.5 | 261.8 | 4.9 / 4.8 | 23 % | 16 | none | -46.9 % |
| 7hjc.52 (64 files) | 3 | 196.5, 200.0, 201.7 | 200.0 | 5.0 / 5.1 | 30 % | 21 | none | **raise to 3** (-59.4 %) |
| 7hjc.79 (4 files) | 1 | 41.1, 46.6, 41.0 | 41.1 | 2.6 / 2.0 | 16 % | 11 | none | |
| 7hjc.79 (4 files) | 2 | 26.3, 31.7, 27.4 | 27.4 | 2.1 / 2.2 | 24 % | 15 | none | -33.3 % |
| 7hjc.79 (4 files) | 3 | 27.3, 27.6, 27.3 | 27.3 | 2.6 / 2.2 | 21 % | 14 | none | -33.6 % |
| all 88 files | 1 | 607.5 | 607.5 | 5.3 / 4.6 | 17 % | 9 | none | |
| all 88 files | 2 | 323.9 | 323.9 | 4.8 / 4.7 | 23 % | 19 | none | -46.7 % |
| all 88 files | 3 | 253.9, 247.0 | 250.5 | 5.9 / 5.1 | 30 % | 20 | none | -58.8 % |

Every run passed with the same skipped test, and every 64- and 88-file run
logged the same 5 `lock timeout` and 1 `deadlock detected` lines in
`postgres-test` (tests that provoke them on purpose), at every `-j`. Result:
`BUDGET[multi-connection]` = 1500 MiB, cap 3, in `scripts/run_tests.sh` and
`scripts/test_run_tests_concurrency_caps.py`; the group saves about 5 min of a
typical MCP-chain `server-affected-db` run. CI keeps its own `-j 1`
multi-connection run. Raw runs and logs: `manager-ctl/evidence/jobs-measure/`
(outside the repo).

## Overlap allow-matrix

The default for unlisted profile pairs is serial. The allow-matrix in
`scripts/run_tests.sh` permits `server-mr + client-all` and
`server-mr + client-affected`. In those pairs, the PostgreSQL-free client
batch can overlap with MeritRank. Client files declaring a `pg` tag run after
MeritRank completes, with both locks. This split also applies to standalone
`client-all` and `client-affected`, preserving the same test batches for
the serial comparison. Passing `server-unit` as the third profile of
an allowed group opts in to running it after the client profile on the CPU
lane of the same stage. Use that opt-in after the unit interference checks.
The installed landing recipes keep their independent server-unit check and
select the MeritRank and affected client pair as one gate command.

Run `python3 scripts/landing_gate_lane_ranking.py` after regenerating the local
Alloy recipes and before the ranking reaches the recipe’s 21-day age limit.
It installs the combined command in the generated recipes and publishes the
ranking. `--dry-run --include-server-unit` previews a stage with all three
profiles.

## Shared-resource interference audit

Use a prepared checkout with dependencies and generated sources in place.
Run dependency upgrades, SDK setup, and workspace-wide code generation
before the paired gate. Those maintenance commands require both locks.

| Resource | Owner / isolation | Test or reason |
|---|---|---|
| `/tmp` | Unscoped cleanup takes both locks | Scoped sweeps ignore the legacy system temp root. The Dart sweep fixture points that root at the live peer and checks preservation. |
| `TMPDIR` | Separate `tentura-test-cpu` and `tentura-test-shared-instance` subdirectories | The Dart sweep fixture observes different effective roots from wrapped commands. |
| `dart_test.kernel.*` | Per-lane TMPDIR | The Dart fixture holds a kernel by descriptor and reopens it after the peer sweeps. |
| Flutter tool files | CPU lane TMPDIR | The Dart fixture verifies held workspace survival and stale workspace cleanup. |
| Test temp files | Per-lane TMPDIR | Dart and Node temp helpers inherit the wrapper’s TMPDIR. |
| `tentura-test-cleanup` state | Per-lane state directory | The Dart fixture checks different state paths and the Python orphan test waits for the CPU exit reaper. |
| Leftover sweep | Per-lane root | The Dart fixture checks that a peer remains live while the current lane removes its own leftovers. |
| Orphan kill | Own TMPDIR and run tag | The Python orphan test uses real tagged processes and observes the peer before and after the CPU exit sweep. |
| Fixed TCP ports | Shared-instance lane or both locks for fixed service endpoints | PostgreSQL-free client fixtures use in-process or loopback test endpoints. Client PostgreSQL integration fixtures run with both locks. |
| Unix sockets | Shared-instance lane for fixed service sockets, otherwise under the lane’s temp root | The client runner talks to its Chrome instance over a loopback port and does not use a fixed service socket. |
| Test server endpoints | Shared-instance lane | Server fixtures that start their own listening servers request loopback port 0. |
| Hasura endpoints | Shared-instance lane | Server PostgreSQL integration tests use the shared service. Client widget and browser fixtures exercise client behavior with test transport. |
| MeritRank endpoints | Shared-instance lane | MR runs wait for the same lock in `test_test_cleanup_lanes.py`. |
| MinIO endpoints | Shared-instance lane | Integration tests own the object-store service. Flutter fixture runs do not need that service. |
| Chrome/WebDriver endpoints | CPU lane and browser-assigned port | `run_overlapping_dot_touch.mjs` discovers its own debugging port in a per-run temp directory. |
| `postgres-test` container | Shared-instance lane or both locks | The wrapper selects it for eligible wrapped tests. Tagged client fixtures such as `request_update_view_recording_wire_test.dart` use real PostgreSQL and can run only after the paired MeritRank profile finishes. |
| Disposable database names | Shared-instance lane and per-test disposable databases | `disposable_pg_target.dart` assigns database names and tears down its databases. |
| Database connection limits | Shared-instance lane and profile concurrency caps | The runner caps server-pg concurrency, caps the multi-connection group at 3 jobs (21 client connections at most, measured) and keeps MR serial. |
| Database lock limits | Shared-instance lane and per-database sessions | The disposable database fixture sets its own lock and idle-transaction limits. |
| Migration advisory lock | Shared-instance lane or both locks | The disposable database harness clones a schema template and acquires the migration advisory lock when building it. Client fixtures can use the same test cluster. |
| MeritRank container | Shared-instance lane | The PG harness also holds a MeritRank suite lock and the wrapper excludes other shared-instance runs. |
| `.dart_tool` | Package-local test outputs, workspace package config prepared before overlap | The paired Flutter commands use `--no-pub`. Workspace dependency refresh and unscoped cache cleanup take both locks. |
| `build_runner` output | Exclusive preparation | The suite uses generated sources from the prepared workspace. The gate’s base setup does code generation before its rerun starts. |
| Pub cache locks | Exclusive dependency preparation and SDK-managed cache locks | Client runs use the prepared package configuration and skip implicit pub resolution. |
| Flutter lockfile | CPU lane | Flutter invocations and the native browser runner share the CPU lock. SDK setup takes both locks. |
| Generated l10n | CPU lane for client output | Localization fixture generation uses a temporary package, and server MR reads server sources. |
| Generated Freezed output | Exclusive preparation | Neither overlapped profile runs workspace Freezed generation. |
| Git working-tree files | Exclusive for shared writes, fixture-owned paths for test data | The client affected selector uses a temporary index and its own snapshot stamp. MR temp reports belong to individual tests. |
| `XDG_RUNTIME_DIR` capacity | Per-lane subdirectories on the same RAM-backed mount | The wrapper checks free space, chunks server files and caps both profiles. The host gate verifies the aggregate slice peak. |

## Serial and combined wall time

On 2026-12-07, the `server-mr` and `client-all` recording with both locks
reserved under `alloy.slice` measured the following wall times before the
client PostgreSQL batch was split out. The serial run took 1847.577 s and
both profiles passed.

| Run | Wall time | Outcome |
|---|---:|---|
| Combined 1 | 1481.087 s | Both profiles passed |
| Combined 2 | 1571.390 s | Both profiles passed |
| Combined 3 | 1448.219 s | Client passed. Three MeritRank cases in `profile_trust_withdrawal_graph_direction_pg_test.dart` timed out. |

The recorded slice `memory.peak` was 35.38 GiB against the 43 GiB ceiling.
The verifier found no kernel-sweep errors. The concurrent log showed client
fixtures using PostgreSQL while the MeritRank tests were in flight. The
logs and command results are in
`/tmp/tentura-lane-evidence-lc5h-reserved.Y8ilFDYm/recording`. Full-suite
acceptance requires a new recording with the PostgreSQL batch split.

Use a quiet window on the owner host with the integration services running.
The recorder reserves both test locks before timing begins and holds them
through all four measurements. The paired profiles can still run concurrently
inside that reservation. Other wrapped tests wait until the recorder exits.

```bash
systemd-run --user --scope --slice=alloy.slice \
  python3 scripts/verify_landing_gate_lanes.py --record /tmp/tentura-lane-evidence
```

The recorder retains the serial run and three combined runs. It checks each
profile outcome, the logs for kernel errors, elapsed times, lane job counts,
and the slice peak. Supply `--include-server-unit` after approving its
interference audit. Replay an existing recording with `--verify`.
