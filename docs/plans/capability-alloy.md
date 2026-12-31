# Alloy implementation programme for attributed statements

Read [product contract](capability-statement-search.md) and [UI handoff](capability-ui.md) including the numbered panels in capability-ui.html. Implementation baseline 7e7ba560c plus the planning branch. The two reviews of the earlier design are historical. The current plan and these work packets govern delivery.

**Tracking epic** — `tentura-g1sp1` · [Fable 5.2 reviews and dispositions](capability-alloy-review.md)

## Reading the graph

| Track | Keys | Handoff |
|---|---|---|
| Baseline and compatibility | A01, R00 | Inventory, executable policy examples and tag-free inputs |
| Consent | D01–D07, D09, G01–G02, V00 | Protected data, lifecycle, Activity and early multi-account proof |
| Retrieval | L00–L06 | Independent lexical path, shared explanations and enabled hybrid integration |
| Inference and delivery | N01–N06, I00–I03, V06 | External assets, Rust and Dart runtime, recovery and release image gates |
| Interfaces | M01–M02, U00–U12, R01–R05 | MCP, Flutter and Request flows using the same contracts |
| Optional email | D08, U13 | Separate opt-in path |
| Retirement | X01–X07 | Remove consumers, producers and contracts before dropping schema |
| Acceptance | V01–V05 | Integrated verification and offline rehearsal |

The table below gives direct blockers. Select a key to jump to its scope and tests. The numbered suffix in Beads records creation order only.

## Execution

Run on a dedicated integration branch containing these documents, with a matching isolated Alloy scheduler root and lane `statement-search`. No scheduler is started by planning. Hold the epic and first child deferred. All other tasks are transitively blocked. At activation verify the scheduler uses the integration worktree and branch with automatic production pushes disabled. Copy or provision the project recipes in its isolated root and verify their implementation roles. Open A01 alone. Keep the parent as a manual container. A lane label routes work, it cannot move code between checkouts. Refresh from ongoing MCP work before activation and before rehearsal. Keep all intermediate changes off production main. One coordinated release, no per-bead deploy, dual-write period or second migration release.

Order is defined by direct prerequisites. Use one landing stream by default. Independent branches of the graph can be prepared separately with a shared integrated base. Serialize edits to migrations/registry, DI, GQL exports, localization catalogs, schema snapshots, coverage and CI config. Serialize shared inbox_card_actions, attention_mini_card, profile_view_body and help_tag_visibility_notice edits too. Always regenerate against the latest landed base. Do not copy stale generated files. Check incremental gates on landing and full gates on the integrated candidate. Prioritize unblocking D01 and N01, then consent and keyword paths, while preparing native and client work.

Complex uses tdd-loop-complex-no-context for security, DB, native, contracts or stateful changes. Medium uses tdd-loop-medium-no-context for bounded changes. The inspected project recipes currently route complex implementation to Astra 6.3 with Opus 5.5 fallback and medium to GPT-6.2 Sol with Sonnet and Composer 2.5 fallbacks. No model override or scheduler changes here. Each named test file is a new deliverable under the corresponding package, written first, then run with the specified existing profile. Do not use a missing file as a red result. Exercise neighboring existing regressions as well. Split a packet only at a tested contract boundary if the implementation audit reveals additional owners.

## Binding requirements for every child

Read AGENTS.md. Keep every landing compilable and preserve existing behavior outside the packet. Historical migrations stay runnable. Choose the next free number at landing. Use the same domain policy from GraphQL V2 and MCP. Update coverage manifest, scoped parity, EN/RU guides and reviewed schema snapshots when public operations change. Keep direct table access closed. Additive APIs precede consumers. R00 owns the omission compatibility matrix before switching clients. Never turn old labels into statements. New accounts and existing accounts start with no migrated statements.

Use the current Tentura mutual visibility predicate and block checks for each required pair, using the existing context for that surface. The subject sees the author and the viewer sees both. Validate before counts, ranking, pagination and transmission. No self bypass for a third party. No private capabilities. Preserve ordinary notes, personal tags and RoomCapabilities. No content in logs. Keep UI navigation and component reuse within AGENTS.md. No hand edits to generated files or goldens. Follow the project version gate, with no child changing the client version.

Use wrapped tests via scripts/run_tests.sh. Each behavior needs failing-before evidence. Server data paths require real PostgreSQL (pg tag, serial mr for MeritRank). Client features need a real transport response through the actual mapper, repository and state into a rendered widget, with compact RU checks. Add browser coverage in the owning packet for focus, keyboard, touch and lifecycle claims. Use scripts/run_client_integration_web_local.sh integration_test/statement_search_test.dart unwrapped for the integrated journey. Non-feature packets use real artifacts or executed subprocesses. Repo readers must carry repo-files. Native PG-independent harnesses invoke the actual crate or CLI from the listed Dart test, isolate heavyweight asset runs in explicit opt-in suites outside ordinary selection and add CI invocation in I03. Never silently skip a required check. Evidence must distinguish unavailable external gates from passing tests.

## Handoff and gates

- **Branch control** — The deferred root is the planning hold. The integration owner provisions PostgreSQL, serial MeritRank, a browser stack and disposable users, Docker, the Rust toolchain and offline dependencies, TENTURA_ENCODER_DIR, a baseline web build outside Git and representative row counts for L02/X07. Verify the respective environment before dispatching dependent work. No human-only bead or second release. The integration owner refreshes the branch against current main before execution and again before V05, reconciles the active MCP epic, renumbers colliding unreleased migrations and reruns the inventory, schema generation, V01 and V02. Inspect every landing for buildability. The existing pipeline runs on main and PRs. Use an isolated local candidate and the new non-deploy validation job, not an ordinary deployment-capable workflow dispatch.
- **Independent paths** — L04 and L05 ship to the integration branch against the unavailable adapter and deterministic fake. No native dependency on the keyword, approval or invitation paths. L06 joins live inference only after both paths have tests. D08 and U13 form the optional digest branch. Only V05 joins U13. If the owner drops the digest, remove that edge and both packets, preserve default Off and omit digest-specific assertions and copy elsewhere.
- **Consent and data** — On the pilot, an agent can present a review but cannot decide or publish on the subject’s behalf. Route these actions to the authenticated client and record the scoped exclusion. Uniform receipts, submission limits, expiry and cooldown apply independently of delivery or decision. Only deliberate notes communicate a decision. Every migration extending storage reuses D01’s no-grants assertion or supplies an equivalent one until D01 lands. Reports follow the restricted moderation retention policy.
- **Environment** — Provision `TENTURA_ENCODER_DIR` as a read-only verified offline bundle for enabled checks. Use licensed distribution only after approval. Keep evaluation questions and background sets disjoint. Never put real queries in the codebase. Honor pass, fail and unavailable separately. Unavailable evidence leaves that gate outstanding. Stage the Rust toolchain, locked dependencies and test bundle before native work. No ordinary package test should need them.
- **Test commands** — New test files and scripts/statement_search/*.sh commands are deliverables of the packet listing them. Scripts run real offline probes and propagate failures. N02 owns native/statement_encoder/Cargo.toml and its lockfile. V05 owns an isolated harness with an old client bundle, real startup check and backup restore. V03 and V06 probes emit measured scorecards. V02 runs the complete browser matrix with in-test viewport changes. The first command is the focused Alloy hint. Additional commands are required evidence, including browser checks. Run from repository root, record executed test counts and failures, and reject zero selected tests. Use `scripts/run_tests.sh server-affected` or `scripts/run_tests.sh client-affected` for the package touched and both for cross-package contracts. Run the package gates through the configured recipe. The server-files profile routes mr-tagged files serially and accepts repo-files and pg. Mark heavyweight native harnesses toolchain. Explicit server-files includes these tags on a provisioned runner. Routine server-unit and normal CI exclude toolchain. Keep asset-dependent suites out of disabled runs, including affected selection, via explicit native selection rules owned by I00. A01 verifies profile selection before native work. Avoid nested cleanup wrappers. Use scripts/test_job.sh for long profiles. The integration owner supplies a trusted local browser stack and any required sandbox flags.

## Release ownership

A01 records proposed defaults with tests. Require product review of abuse ownership, limits, retention and pilot budgets before release. N01 uses the local model bundle. Operators supply a licensed distribution location and consented questions for release validation. Use the searchexp checkout only for reference extraction, no CI dependency on it. Embedded Rust must remain optional in the existing server image. No new service, no baked weights. No user messages or external writes in fixtures.

Before release, the operator requires V05 rehearsal evidence, approved model distribution and consented pilot results, product review of EN/RU phone and wide flows and legal copy, matching bundle rollback and tested backup. Run server-gates, client-gates, both affected profiles, server-regression, serial MR, client-all, MCP parity, localization, web browser suite and full CI including PostgreSQL. Use the prescribed detached wrapper for long profiles. The release operator sets the server floor in packages/server/lib/env.dart for the exact release, verifies overrides, runs one normal push-time bump and verifies client floor and web asset consistency, run scripts/prepush_ci_check.sh, then release through one coordinated maintenance window per §5. No bead authorizes live migration or deployment.

## Dependency map

65 children, 136 direct blocking edges, 60 complex and 5 medium. One longest chain by task count (18 tasks, not an elapsed-time estimate) runs through A01 → D01 → D02 → D03 → D04 → D05 → G01 → V00 → L04 → L05 → U11 → U12 → X02 → X04 → X05 → X06 → X07 → V05.

| Key | Bead | Class | Requires | Deliverable |
|---|---|---|---|---|
| [A01](#packet-a01) | tentura-g1sp1.1 | complex | — | Freeze the replacement contract and executable inventory |
| [R00](#packet-r00) | tentura-g1sp1.2 | complex | A01 | Verify and permit tag-free legacy requests |
| [D01](#packet-d01) | tentura-g1sp1.3 | complex | A01 | Store revisioned statements and protected review records |
| [D02](#packet-d02) | tentura-g1sp1.4 | complex | D01 | Centralize viewer and subject visibility |
| [D03](#packet-d03) | tentura-g1sp1.5 | complex | D02 | Verify shared Requests and abuse safeguards |
| [D04](#packet-d04) | tentura-g1sp1.6 | complex | D03 | Create, publish, revise and withdraw |
| [D05](#packet-d05) | tentura-g1sp1.7 | complex | D04 | Review exact revisions and moderate responses |
| [D06](#packet-d06) | tentura-g1sp1.8 | complex | D05 | Deliver pending reviews through Activity |
| [D09](#packet-d09) | tentura-g1sp1.9 | complex | D06 | Deliver confidential response cards |
| [D07](#packet-d07) | tentura-g1sp1.10 | complex | D06 | Project feedback prompts from finalized cooperation |
| [G01](#packet-g01) | tentura-g1sp1.11 | complex | D05 | Expose statement and review operations in GraphQL V2 |
| [V00](#packet-v00) | tentura-g1sp1.12 | complex | G01, D06 | Prove the early consent slice |
| [G02](#packet-g02) | tentura-g1sp1.13 | complex | G01, D07, D09 | Expose Activity and prompt actions |
| [D08](#packet-d08) | tentura-g1sp1.14 | complex | G02 | Respect digest preferences for outstanding reviews |
| [L00](#packet-l00) | tentura-g1sp1.15 | complex | A01 | Tokenize exact terms and language variants |
| [L01](#packet-l01) | tentura-g1sp1.16 | complex | D05, L00 | Index multilingual exact tokens and word forms |
| [L02](#packet-l02) | tentura-g1sp1.17 | complex | L00 | Add lexical content coverage to Field |
| [L03](#packet-l03) | tentura-g1sp1.18 | complex | L00 | Merge authorized keyword and semantic ranks |
| [N01](#packet-n01) | tentura-g1sp1.19 | complex | A01 | Pin model assets and generate reference fixtures |
| [N02](#packet-n02) | tentura-g1sp1.20 | complex | N01 | Run the encoder in a Rust library |
| [I00](#packet-i00) | tentura-g1sp1.21 | complex | N02 | Establish native CI and target linkage early |
| [V06](#packet-v06) | tentura-g1sp1.22 | complex | N02, L03 | Measure the encoder and ranking before integration |
| [N03](#packet-n03) | tentura-g1sp1.23 | complex | N02, V06, I00 | Bound the native queue and FFI lifecycle |
| [N04](#packet-n04) | tentura-g1sp1.24 | complex | N03, L03 | Share one optional Dart encoder isolate |
| [N05](#packet-n05) | tentura-g1sp1.25 | complex | L02, L01, N01 | Persist current indexing work and rebuild generations |
| [N06](#packet-n06) | tentura-g1sp1.26 | complex | N05, N04 | Consume indexing work and recover native crashes |
| [L04](#packet-l04) | tentura-g1sp1.27 | complex | L02, L03, V00, L01 | Serve keyword Field and reserve the hybrid contract |
| [L05](#packet-l05) | tentura-g1sp1.28 | complex | L04 | Serve Request-specific recipient suggestions |
| [L06](#packet-l06) | tentura-g1sp1.29 | complex | L04, L05, N06 | Enable semantic retrieval on the same contracts |
| [M01](#packet-m01) | tentura-g1sp1.30 | complex | G02, V00 | Provide scoped statement and Activity MCP tools |
| [M02](#packet-m02) | tentura-g1sp1.31 | complex | L05, M01 | Expose hybrid Field and Forward through MCP |
| [U01](#packet-u01) | tentura-g1sp1.32 | complex | G01 | Build statement transport and scoped client state |
| [U00](#packet-u00) | tentura-g1sp1.33 | complex | U01, V00 | Provide reusable browser fixtures and navigation harness |
| [U02](#packet-u02) | tentura-g1sp1.34 | medium | U01 | Show attributed profile statements and detail |
| [U03](#packet-u03) | tentura-g1sp1.35 | complex | U02, U00 | Compose named and self-authored statements |
| [U04](#packet-u04) | tentura-g1sp1.36 | complex | U03 | Manage, edit, remove and withdraw statements |
| [U05](#packet-u05) | tentura-g1sp1.37 | complex | G02, U01, U00 | Deliver live review and response cards in Activity |
| [U06](#packet-u06) | tentura-g1sp1.38 | complex | U05 | Approve or decline with an optional return note |
| [U07](#packet-u07) | tentura-g1sp1.39 | complex | U05, U03 | Prompt collaborators after closure |
| [U08](#packet-u08) | tentura-g1sp1.40 | medium | U03, U05, R00 | Preserve invitation setup and capability prompt |
| [U13](#packet-u13) | tentura-g1sp1.41 | medium | D08, U05 | Add opt-in statement digest toggle |
| [U09](#packet-u09) | tentura-g1sp1.42 | complex | L04, U01 | Consume unified search and handle invalidation |
| [U10](#packet-u10) | tentura-g1sp1.43 | complex | U09, U02, U00 | Integrate Field map, previews and directory |
| [U11](#packet-u11) | tentura-g1sp1.44 | complex | L05, U09 | Replace Forward sorting and evidence |
| [R01](#packet-r01) | tentura-g1sp1.45 | complex | A01 | Persist visual hero choices independent of taxonomy |
| [R02](#packet-r02) | tentura-g1sp1.46 | complex | R01, R00 | Replace Request needs with independent cover controls |
| [R03](#packet-r03) | tentura-g1sp1.47 | medium | R02 | Clean up shared Request presentation |
| [U12](#packet-u12) | tentura-g1sp1.48 | complex | U11, U00, R00, R03 | Review recipients and preserve ordinary forwarding |
| [R04](#packet-r04) | tentura-g1sp1.49 | complex | R02, R00 | Retire help taxonomy from participation and closure |
| [R05](#packet-r05) | tentura-g1sp1.50 | complex | U03, R00 | Remove private capability entry on contacts and imports |
| [I01](#packet-i01) | tentura-g1sp1.51 | complex | N04, I00 | Build the native library in existing server pipelines |
| [I02](#packet-i02) | tentura-g1sp1.52 | complex | I01 | Provision verified external model bundles |
| [I03](#packet-i03) | tentura-g1sp1.53 | complex | I02, N06, L06 | Run enabled and disabled runtime gates in CI |
| [X01](#packet-x01) | tentura-g1sp1.54 | complex | U04, U06, U07, U08, U10, U12, R03, R04, R05 | Detach final client consumers and schema documents |
| [X02](#packet-x02) | tentura-g1sp1.55 | complex | U12, R04, D07 | Detach Request and cooperation evidence producers |
| [X03](#packet-x03) | tentura-g1sp1.56 | complex | R05, U08, M01 | Stop private label writes and invitation seeding |
| [X04](#packet-x04) | tentura-g1sp1.57 | complex | M02, X02, X03, R01 | Retire legacy MCP operations and payload fields |
| [X05](#packet-x05) | tentura-g1sp1.58 | complex | X01, X04 | Remove obsolete GraphQL and server read contracts |
| [X06](#packet-x06) | tentura-g1sp1.59 | complex | X05 | Retire legacy engine and background work |
| [X07](#packet-x07) | tentura-g1sp1.60 | complex | X06 | Drop obsolete schema in a forward migration |
| [V01](#packet-v01) | tentura-g1sp1.61 | complex | M02, U06, U10, U12, L06, V00 | Prove cross-surface revocation with real accounts |
| [V02](#packet-v02) | tentura-g1sp1.62 | complex | X01, V01, X05 | Exercise the integrated client under navigation and resize |
| [V03](#packet-v03) | tentura-g1sp1.63 | complex | L05, I03, V06, L06 | Evaluate multilingual retrieval and define release evidence |
| [V04](#packet-v04) | tentura-g1sp1.64 | medium | X05, U07, U08, I02 | Publish final vocabulary, privacy and migration guidance |
| [V05](#packet-v05) | tentura-g1sp1.65 | complex | X07, V02, V03, V04, U13 | Rehearse one coordinated cutover and release gates |

## Packets

<a id="packet-a01"></a>

### A01 · Freeze the replacement contract and executable inventory

Map production capability readers, writes, GQL documents, Hasura roles, jobs, MCP tools, fixtures and persisted keys to the removal owners below. Add a repo-files inventory check and versioned fixtures in docs/plans/statement-search/ covering operations, IDs, pagination, errors, Activity kinds, model states and rollout boundaries. Record dated baselines for migration head and MCP coverage. Decide explicit pilot caps, resubmit cooling, moderation owner, retention, speed and quality budgets as measurable proposed defaults for owner review before release. Anchor the inventory in query_capability*, mutation_beacon*, mcp_knowledge_writes.dart, packages/client/lib/data/gql/schema.graphql and actual migrations through the current registry (m0404 at planning). Include tests, seeds, operations, legal copy, deep links, logs and every panel 01–50. Revalidate the 9baf17dbc gallery anchors against current main. Freeze old startup and version-handshake documents. Changes to operation fixtures require reviewed diffs and real transport replay. Specify uniform author-visible receipt and retry policy, Undo window, pilot size and query-count budget. No code generated from unreviewed prompts. Provide minimal contract examples and inventory only. Each feature owner expands its fixtures. Add a toolchain-tagged canary that server-files selects explicitly and ordinary server-unit and CI skip. Record proposed rehearsal row counts and a digest manifest for the operator-provided baseline web build, stored outside Git.

**Acceptance** — A new unowned legacy reference or uncovered operation fails the check. Exercise current real tools/list and Field PG fixtures. Exempt historical migrations and unrelated RoomCapabilities. Every downstream owner can locate its contract and tests without the sibling checkout.

`scripts/run_tests.sh server-files test/statement_search/a01_inventory_test.dart`

<a id="packet-r00"></a>

### R00 · Verify and permit tag-free legacy requests

Make capability inputs optional for Request create/edit and children, offers, closure, forward reasons, phantoms and invitation setup in GraphQL and MCP. Inventory omission versus empty values. Omitted values never synthesize evidence. Keep existing clients buildable on the isolated branch. Supply a machine-checked compatibility matrix where omission already works.

**Acceptance** — Real PG transport tests replay old and new payloads with and without these fields. Preserve authorization and unrelated validation. Any retained legacy producer is assigned to X02 or X03. Confirm coverage and generation stay green.

`scripts/run_tests.sh server-files test/statement_search/r00_optional_inputs_pg_test.dart`

<a id="packet-d01"></a>

### D01 · Store revisioned statements and protected review records

Add forward migrations, Drift schema and ports for identity, immutable revisions, current pointer, explicit decision, withdrawal, optional Request association and author-only response. Use server-only access, unique revision and idempotency keys, retention and deletion rules. Reserve no migration numbers in advance. Provide a shared deny-direct-grants assertion for all new tables. Cover author and subject erasure, response retention, restricted report copies and authorized exports where supported.

**Acceptance** — Fresh and upgraded PG agree. Direct roles cannot select or mutate. Invalid cross-revision links, duplicate decisions and orphan responses fail. Account removal retains no discoverable text. Old data unchanged.

`scripts/run_tests.sh server-files test/statement_search/d01_storage_pg_test.dart`

<a id="packet-d02"></a>

### D02 · Centralize viewer and subject visibility

Build the shared batched eligibility reader beside PersonVisibilityRepository. Use the existing mutual visibility predicate, context and block rules for B seeing A, C seeing A and C seeing B, within the same read snapshot. Evaluate B under B’s identity. Separate self, owner, review and discovery policies. No bond-only discovery, global score changes or per-row network queries. Start in packages/server/lib/data/repository/person_visibility_repository.dart. Reuse mutuallyVisiblePeerIds, not broader personVisiblePeerIds. Keep visibility memoization within the authorized read scope. Pin context within a read. Build reusable A/B/C/D PG fixtures for subsequent transport tests. Exclude the seeker as subject only. Count approved statements they wrote about other visible people; self-pairs need no visibility check. Measure number of SQL round trips and underlying per-ego work at A01 cap. No unbounded N+1.

**Acceptance** — PG and serial MR fixtures independently break each check, either block direction, deleted identities and context changes. Loss of B seeing A suspends all discovery, restored eligibility restores unchanged approval. Deny on failed policy lookup. Show bounded query count.

`scripts/run_tests.sh server-files test/statement_search/d02_visibility_pg_test.dart`

Additional evidence commands

- `scripts/run_tests.sh server-files test/statement_search/d02_visibility_mr_pg_test.dart`

<a id="packet-d03"></a>

### D03 · Verify shared Requests and abuse safeguards

Implement the shared Request picker and validator using recorded participation for both parties and current Request access. Include participants while open and after closure. Exclude Posts, spectators, forwarded-only and declined offers. Add rate and breadth limits, uniform submission cooldown and expiry independent of visibility or review outcome from A01 with transaction-safe counters.

**Acceptance** — Prove arbitrary IDs, inaccessible Requests, stale links, and competing reservations at the limit cannot bypass checks. Unlinked validation requires no prior collaboration. Filter existence, link and title together for readers.

`scripts/run_tests.sh server-files test/statement_search/d03_links_and_limits_pg_test.dart`

<a id="packet-d04"></a>

### D04 · Create, publish, revise and withdraw

Implement the server author commands and owner list through domain ports. Explicit Publish for self. Third-party writes start pending even when initially invisible. Avoid target enumeration for known opaque references. Edits including link changes unpublish the old version. Retain owner withdrawal after access loss. Emit transactional change records for downstream consumers. Use D03 counters in the transaction. Unclaimed phantoms cannot become targets. Make submit/retry responses, list, status, quota and expiry observations indistinguishable across pending, declined, blocked, invisible and unavailable opaque IDs. No fake public records.

**Acceptance** — PG tests cover duplicate retries, invisible and blocked pairs, unknown IDs, concurrent edit/withdraw, self publish and stale version failure. Author receipts reveal no delivery or review state. Prior approval cannot transfer to edits. Submit successfully without collaboration and prove repeated retries consume only one quota slot.

`scripts/run_tests.sh server-files test/statement_search/d04_authoring_pg_test.dart`

<a id="packet-d05"></a>

### D05 · Review exact revisions and moderate responses

Implement subject review/read/remove and approve or decline with an optional author-only response. Lock and recheck revision, link and policy. Add report records for statement and note with restricted handling and existing moderation destination. Expose eligible profile list and detail from the same cases.

**Acceptance** — Race edits and blocks against decisions. One decision and at most one response commit. No response on empty or stale decision. Unauthorized reads reveal nothing. Removal immediately revokes discovery. Reports reach restricted review without exposing a note to ordinary users. Compare silent decline to still pending through author APIs. An intentional return note is the sole response exception. Enforce report-copy retention and least privilege.

`scripts/run_tests.sh server-files test/statement_search/d05_decisions_pg_test.dart`

<a id="packet-d06"></a>

### D06 · Deliver pending reviews through Activity

Project pending items into InboxRepository and attention counts. Reconcile on reads, change events and periodic graph catch-up. Guard IDs, badges, push queue, deep links, read synchronization and realtime invalidations. Use generic alerts and reauthorize at send and resume.

**Acceptance** — PG hidden → visible → hidden → visible yields one unresolved card, no repeated alert, no hidden count or payload. Resolve on decision, edit, expiry or withdrawal. No actor-specific realtime event for invisible submissions. Replayed jobs are idempotent.

`scripts/run_tests.sh server-files test/statement_search/d06_review_delivery_pg_test.dart`

<a id="packet-d09"></a>

### D09 · Deliver confidential response cards

Add separate Activity response items keyed to the exact reviewed revision and note. Reauthorize both parties before emission, count, open and resume. Reuse D06 infrastructure. Connect abuse reporting and erasure. No notes in push, digest, exports to other users or agent logs.

**Acceptance** — PG tests cover approval and decline with and without a note, retries, expiry, edit and block. One author-only response for an intentional note. Hide on access loss, including stale notification paths. No public text mutation.

`scripts/run_tests.sh server-files test/statement_search/d09_response_delivery_pg_test.dart`

<a id="packet-d07"></a>

### D07 · Project feedback prompts from finalized cooperation

Hook ClosureFinalizeCase through durable post-commit events. Key one optional Activity card by viewer, Request and closure epoch. Compute eligible co-participants, progress, three-day Later, Undo and Dismiss across devices. Separate feedback from settlement and evaluation.

**Acceptance** — Replay and invalidate finalization, race duplicate writes and advance fake time. Suppress empty, invalid or finished cards. Exclude hidden faces and counts. Posting feedback changes progress only after submission. No pairwise or email alerts. Use A01 Undo interval. Distinguish closing from Later.

`scripts/run_tests.sh server-files test/statement_search/d07_cooperation_pg_test.dart`

<a id="packet-g01"></a>

### G01 · Expose statement and review operations in GraphQL V2

Bind session to the new domain cases in server GraphQL query and mutation controllers, including profile details, management, shared Request list, decisions, reports and withdrawals. Additive schema only. Refresh schema, operation inventory and codegen through repository tools.

**Acceptance** — Real authenticated GQL PG round trips for each operation. Reject forged actor and stale tokens. Omit inaccessible links, protected metadata and response text. Schema and production clients remain compatible during assembly. Replay A01 response fixtures against live authorized operations.

`scripts/run_tests.sh server-files test/statement_search/g01_statement_api_pg_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart'`

<a id="packet-v00"></a>

### V00 · Prove the early consent slice

Extend D02 fixtures with authenticated GQL actors and the live Activity projection. Add a reusable transition runner with clean database reset and a leak detector for stale author IDs, counts and payloads. Supply reusable data for Field and MCP suites.

**Acceptance** — Prove submit while invisible, regain visibility, approve, read attributed detail, revoke and withdraw through real transports. An intentionally contaminated fixture must fail the detector. No dependency on Rust or email.

`scripts/run_tests.sh server-files test/statement_search/v00_consent_journey_pg_test.dart`

Additional evidence commands

- `scripts/run_tests.sh server-files test/statement_search/v00_consent_journey_mr_pg_test.dart`

<a id="packet-g02"></a>

### G02 · Expose Activity and prompt actions

Wire the new inbox variants into GQL V2 list/count/detail and realtime contract, including author response detail, Later, Undo and Dismiss. Add typed actions with session-bound IDs and regenerate schema artifacts.

**Acceptance** — Real PG transport shows complete lifecycle, unknown-kind tolerance, action persistence and no leaks from guessed IDs, stale notifications or badge races. Replay A01 response fixtures against live authorized operations.

`scripts/run_tests.sh server-files test/statement_search/g02_activity_api_pg_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart'`

<a id="packet-d08"></a>

### D08 · Respect digest preferences for outstanding reviews

Extend EmailDigestCase and notification preferences for the optional off-by-default weekly summary. Limit to newly eligible outstanding reviews, respecting Off, Daily and Weekly. Store send watermark and use a fake transport. This is the only optional scope beyond the core flows. Own the preference GQL field, MCP parity and additive schema. Do not require the toggle for the default-off behavior.

**Acceptance** — Fake clock and PG demonstrate one generic summary at most per week, no stale names, text, counts or Request details. Retries, snoozes, old unresolved items and either Off setting cannot trigger extra mail. At send time test hidden → visible → hidden. Own digest-specific privacy and operator guidance.

`scripts/run_tests.sh server-files test/statement_search/d08_digest_pg_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart'`

<a id="packet-l00"></a>

### L00 · Tokenize exact terms and language variants

Build the shared Unicode tokenizer and PG dictionary adapter for parallel Dutch and English Latin plus Russian Cyrillic. Preserve offsets and technical punctuation. Treat SQL wildcards literally. No locale detection, global term statistics or duplicate credit.

**Acceptance** — Test real PG stemming and original-text highlights including C, C++, C#, .NET, Go, surrogate pairs, decomposed accents, NL compounds and mixed scripts. Distinct terms count once. Include a PG-tagged suite.

`scripts/run_tests.sh server-files test/statement_search/l00_tokens_pg_test.dart`

<a id="packet-l01"></a>

### L01 · Index multilingual exact tokens and word forms

Consume L00 and implement PG lexical records with GIN where justified. Index approved statements synchronously on lifecycle transitions. Match ordered exact tokens before stop words, parallel Dutch/English Latin and Russian Cyrillic dictionaries, distinct terms once. Preserve original attribution and offsets.

**Acceptance** — PG probes for C, C++, C#, .NET, Go, wildcards, Russian cases, NL compounds and mixed queries. No locale dependency, double credit or hidden global statistics. Withdraw, edit and rollback remove hits immediately. Show plans for representative data.

`scripts/run_tests.sh server-files test/statement_search/l01_statement_index_pg_test.dart`

<a id="packet-l02"></a>

### L02 · Add lexical content coverage to Field

Extend FieldSearchReader and field_population_sql with current Request title/description and Post title/root keyword candidates. Maintain source revisions on all publication, edit, deletion and expiry paths. Add resumable lexical backfill for existing readable content and stable text-only pagination. Use L00 for both document and query processing. Measure backfill at the rehearsal scale.

**Acceptance** — Compare with existing names, handles and title/root search. PG tests cover unpublished, hidden, closed, expired and blocked content, no replies or Questions. Backfill twice during edits and verify current results only. Map viewport does not alter search.

`scripts/run_tests.sh server-files test/statement_search/l02_field_content_pg_test.dart`

<a id="packet-l03"></a>

### L03 · Merge authorized keyword and semantic ranks

Implement pure ranking and explanation selection over eligible per-type inputs. Exact identity/title then whole terms, distinct term coverage and proximity, centered maximum per subject, stable ties, reciprocal rank fusion per design with configurable pilot k. Use synthetic vector fixtures and avoid cross-type score comparisons. Own the pure query encoder port, deterministic fake and unavailable adapter. Publish a stable result shape for both paths. Run centered dot products in Dart over authorized normalized vectors.

**Acceptance** — Golden-free deterministic tests for competing authors, different path winners, duplicates, name-only and semantic-only hits, missing embeddings, neutral weak wording and hidden evidence removed before ranks. Use uncentered normalized similarity for Requests and Posts. Center only people statements. Never add duplicate witness bonuses.

`scripts/run_tests.sh server-files test/statement_search/l03_rank_fusion_test.dart`

<a id="packet-n01"></a>

### N01 · Pin model assets and generate reference fixtures

Create manifest tooling and small redistributable fixtures from searchexp at 84263d2. Pin graph, external weights, tokenizer, runtime, pooling, query/passage prompts, multilingual background and license evidence. Stage an authorized local bundle for tests via explicit path. Keep weights outside Git and build contexts. Local inputs under ../searchexp/models/gemma-mini20-hub and scripts/coverage_experiment.py. Provide an explicit offline mount to the sandbox. Never fetch on server startup.

**Acceptance** — Offline manifest verification detects wrong bytes, missing sidecars and version mismatches. Reproduce NL/EN/RU vectors and passage means against capsearch/embed.py with recorded CPU tolerance. CI can consume fixtures without the sibling checkout. No external publication.

`scripts/run_tests.sh server-files test/statement_search/n01_model_manifest_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/model_manifest.sh`

<a id="packet-n02"></a>

### N02 · Run the encoder in a Rust library

Implement a locked Rust crate for the target runtime, exact tokenization, truncation, pooling, normalization and centered passage calculations against N01. Load model files from a supplied directory. Bound CPU threads and memory. No service or image.

**Acceptance** — Wrapped native unit and mounted real model tests compare vectors and scores to the reference, including mixed scripts, long and empty inputs, malformed files, offline startup and one session per instance. Prove compatible runtime linkage.

`scripts/run_tests.sh server-files test/statement_search/n02_native_encoder_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- cargo test --locked --manifest-path native/statement_encoder/Cargo.toml`
- `scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/native_encoder.sh`

<a id="packet-i00"></a>

### I00 · Establish native CI and target linkage early

Extend CI selection and locked Cargo checks for native paths. Probe the built library against the runtime image base and run N01–N02 fixtures on a trusted runner. Provide non-deploy validation for the integration branch, including strict trust boundaries for licensed assets. Own native_linkage.sh to execute a load and inference probe against the actual target base on a trusted host.

**Acceptance** — scripts/test_ci_changes.py covers native and unrelated diffs. Compile and load on the real target base. Refuse missing assets on enabled jobs. Fork jobs receive no credentials. No branch push can publish or deploy through these checks.

`scripts/run_tests.sh server-files test/statement_search/i00_native_ci_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- python3 scripts/test_ci_changes.py`
- `scripts/run_with_test_cleanup.sh -- cargo test --locked --manifest-path native/statement_encoder/Cargo.toml`
- `scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/native_linkage.sh`

<a id="packet-v06"></a>

### V06 · Measure the encoder and ranking before integration

Build an offline executable scorecard for synthetic NL, EN and RU examples using the exact N02 outputs and L03 ranking. Measure cold and warm memory, CPU parity and queue budget assumptions at A01 cap. Include an intentionally bad vector to test the guard.

**Acceptance** — Reference tolerance and footprint checks identify a bad build. Fail if cold/warm memory or latency exceeds the A01 reference thresholds. Require measured pass before N03. No synthetic claims about product quality.

`scripts/run_tests.sh server-files test/statement_search/v06_reference_scorecard_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/reference_scorecard.sh`

<a id="packet-n03"></a>

### N03 · Bound the native queue and FFI lifecycle

Expose a versioned C ABI with ownership, bounded enqueue, response collection, correlation, panic containment, cancellation and shutdown. A dedicated native thread owns one session. Reserve interactive capacity under indexing load.

**Acceptance** — Native tests cover ABI mismatch, simultaneous clients, queue overflow, cancelled requests, memory ownership, corrupt data and worker join. Stress repeated startup/shutdown with a test runtime. No callback into a dead Dart port.

`scripts/run_tests.sh server-files test/statement_search/n03_ffi_queue_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- cargo test --locked --manifest-path native/statement_encoder/Cargo.toml`

<a id="packet-n04"></a>

### N04 · Share one optional Dart encoder isolate

Integrate the server worker lifecycle and Env. Start one isolate per server process, route worker ports, negotiate ABI, set request deadlines and separate semantic readiness from server liveness. Disable before native loading. Use L03 fake and unavailable implementations.

**Acceptance** — Exercise actual worker startup and shutdown with multiple HTTP/task workers. Disabled AOT and standard tests run without assets or native code. Enabled mounted smoke verifies one instance, timeouts, responsive unrelated requests, cleanup and degraded mode.

`scripts/run_tests.sh server-files test/statement_search/n04_isolate_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- cargo test --locked --manifest-path native/statement_encoder/Cargo.toml`
- `scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/isolate.sh`

<a id="packet-n05"></a>

### N05 · Persist current indexing work and rebuild generations

Add PG jobs and derived records keyed by source revision, model and background. Enqueue eligible statement and content changes in source transactions. Backfill in bounded chunks and stage a compatible generation before atomic switch. Reconcile missed changes after disable or rollback. Store normalized float32 vectors in PG bytea with validated dimension, format, digest and a mean only for statements. Purge all retained generations on withdrawal, edit or erasure. Use one job contract for all types.

**Acceptance** — Race approve/edit/delete during backfill and generation swap. PG tests prove atomicity, no pending text, obsolete completion rejection, rollback catch-up, index purge and resumable progress. Literal results never wait for jobs.

`scripts/run_tests.sh server-files test/statement_search/n05_index_jobs_pg_test.dart`

<a id="packet-n06"></a>

### N06 · Consume indexing work and recover native crashes

Implement leased consumption, bounded retry, poison-revision quarantine, process restart guard and protected health metrics. Record in-flight work before native calls. Include interactive crash protection without persisting user queries. Keep liveness and keyword search independent. Disable core dumps, sanitize stderr and use process-level crash counters for query work with no raw input or persistent query fingerprints.

**Acceptance** — Use PG plus a disposable child process to inject a native abort and stale lease. Assert bounded restart, quarantine, automatic safe mode and manual recovery, no repeated crash loop or query text in logs. Verify interactive priority and safe multi-worker shutdown.

`scripts/run_tests.sh server-files test/statement_search/n06_crash_recovery_pg_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/crash_recovery.sh`

<a id="packet-l04"></a>

### L04 · Serve keyword Field and reserve the hybrid contract

Wire keyword sources and L03 unavailable or fake adapter into FieldSearchReader. Expose typed empty, degraded and attribution states before native integration. Validate A01 fixtures. Authorize fresh candidate sets before scoring and limiting, guard cursors and recheck revision on page changes. Wire additive typed GQL fields and match reasons through QueryFieldSearch.

**Acceptance** — Real GQL PG and MR fixtures run the A/B/C/D scenario with keywords and deterministic fake vectors. Verify counts, ties, stable pagination, content-only groups, stale page refresh, blocked author, keyword fallback during timeout and no hidden effects. Test independent map filters. Verify real keyword-only PG search with no native assets.

`scripts/run_tests.sh server-files test/statement_search/l04_field_api_pg_test.dart`

Additional evidence commands

- `scripts/run_tests.sh server-files test/statement_search/l04_field_api_mr_pg_test.dart`
- `scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart'`

<a id="packet-l05"></a>

### L05 · Serve Request-specific recipient suggestions

Build a replacement alongside ForwardBandCase. Check readable Request and existing recipient eligibility. Derive editable literal query from title/description, reuse L04 ranking for people only. Handle unsaved drafts explicitly. Revalidate recipients on send and keep ordinary bond-only selection. Own additive GraphQL operation and transport tests for U11. Use title then description, deterministic whitespace normalization and token-boundary truncation to the encoder budget. Never synthesize a rewrite or send editor text to recipients.

**Acceptance** — PG tests include inaccessible Request, draft, duplicate recipients, selection with no statement, loss of eligibility vs loss of explanation, disabled encoder and no automatic send. Outgoing payload excludes evidence, search and hidden identities.

`scripts/run_tests.sh server-files test/statement_search/l05_forward_api_pg_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart'`

<a id="packet-l06"></a>

### L06 · Enable semantic retrieval on the same contracts

Connect the live optional encoder and N05 generations to Field and Forward. Infer outside the DB snapshot. Retrieve only authorized current vectors. Reuse L03 scores, explanations and pagination. Discard mismatched versions. Enforce A01 latency and memory budgets.

**Acceptance** — PG and MR repeat keyword tests with both paths active, including seeker-as-subject exclusion, races, deadlines and fallback. Test real mounted AOT separately in I03. Provide enabled and disabled scenarios to V01. Run the hidden-author case through Field and Forward in keyword-only, semantic-only and combined modes. Use a test-only selector.

`scripts/run_tests.sh server-files test/statement_search/l06_live_hybrid_pg_test.dart`

Additional evidence commands

- `scripts/run_tests.sh server-files test/statement_search/l06_live_hybrid_mr_pg_test.dart`

<a id="packet-m01"></a>

### M01 · Provide scoped statement and Activity MCP tools

Use the production MCP registry and shared domain cases for statements, review, reporting, note reads and prompts. Enforce grants, actor binding, idempotency and exact-revision consent. Update coverage and guides. Pilot consent rule: MCP may retrieve the authorized review and link to Activity. Only first-party authenticated decision or self-publication is sufficient. Exclude direct MCP decisions and self-publish with documented parity reasons. Test raw confirm=true, forged credentials and replay cannot bypass consent. Use existing agent operation confirmations for permitted outward submissions.

**Acceptance** — Production tools/list and calls with limited/full grants match GQL visibility and errors. Test forged IDs, replay, hidden subjects and authors and note confidentiality including agent activity logs. Document exclusions with reasons.

`scripts/run_tests.sh server-files test/statement_search/m01_consent_tools_pg_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart'`

<a id="packet-m02"></a>

### M02 · Expose hybrid Field and Forward through MCP

Adapt existing Field and recipient tools for grouped search and attribution, scoped source links, disabled status and manual send checks. Reuse shared readers. Add grant-specific guides and coverage records. Leave legacy tool removal to X04.

**Acceptance** — Real PG registry tests compare authorized order, counts, snippets and omission with GQL. Include hidden authors, wrong context, disconnected accounts, inaccessible Request and stale send. No implicit publication or forwarding.

`scripts/run_tests.sh server-files test/statement_search/m02_search_tools_pg_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart'`

<a id="packet-u01"></a>

### U01 · Build statement transport and scoped client state

Create client GQL operations, Ferry adapters, domain repositories and DI for statements and review, shared Request picker and reports. Add session-keyed invalidation, revision conflicts and failure recovery. Connect a minimal real profile read surface for vertical testing. Panels 08–16. Use the committed client schema.graphql and update it from G01 before generating operations. Share session invalidation with U05/U09.

**Acceptance** — Transport → mapper → repository → rendered profile test covers self and named text, omitted links, owner withdrawal without discovery, stale decisions, account switch and cache purge. No pending or note text in shared caches.

`scripts/run_tests.sh client-files test/statement_search/u01_profile_transport_test.dart`

<a id="packet-u00"></a>

### U00 · Provide reusable browser fixtures and navigation harness

Implement test-only actor switching, deterministic seeding, cleanup and resize helpers in client integration support. Add an executable profile read and logout round trip. Use local disposable identities and existing QA helpers only. No production bypass.

**Acceptance** — Prove session isolation on web with two actors and validate reusable helper failures in client tests. Supply the setup for later browser journeys. Test infrastructure must refuse external targets.

`scripts/run_tests.sh client-files test/statement_search/u00_browser_support_test.dart`

Additional evidence commands

- `scripts/run_client_integration_web_local.sh --browser-dimension 375x667 integration_test/statement_search_browser_support_test.dart`

<a id="packet-u02"></a>

### U02 · Show attributed profile statements and detail

Panels 08, 10, 11. Replace the profile evidence strip and drill-down in profile_view with attributed sentences, own section, correct author action, optional readable Request and Report. Preserve contact tags and identity editing. Expose action slots for U03/U04.

**Acceptance** — Show original quote and correct author, with no dangling divider or row after access loss. Test shared and own profiles, inaccessible links, report targeting, long names, dark mode and EN/RU at 375×667.

`scripts/run_tests.sh client-files test/statement_search/u02_attribution_test.dart`

<a id="packet-u03"></a>

### U03 · Compose named and self-authored statements

Panels 09, 12, 19, 43. Implement reusable composer with audience, explicit Publish or Send for approval, unlinked path, verified single Request list and removal. Retain unsent text on retry. Connect profile actions, keyboard-safe layout and accessible navigation.

**Acceptance** — Test author without shared work, empty list, forged link refusal, access loss during edit and no silent resubmit. Verify private naming remains separate and success confirms storage only. Include web keyboard and return path.

`scripts/run_tests.sh client-files test/statement_search/u03_composer_test.dart`

Additional evidence commands

- `scripts/run_client_integration_web_local.sh --browser-dimension 375x667 integration_test/statement_search_composer_test.dart`

<a id="packet-u04"></a>

### U04 · Manage, edit, remove and withdraw statements

Panels 11, 13, 14, 35. Wire owner and Written by me management into settings, replace routing mutes and redirect obsolete links. Reuse composer. Display exact text before destructive actions. Preserve reporting and withdrawal independently of discovery.

**Acceptance** — Test stale deep link, edit requiring reapproval, self republish, removal, withdrawal after block, empty list and cross-device invalidation. Verify submitted feedback never reveals delivery state.

`scripts/run_tests.sh client-files test/statement_search/u04_management_test.dart`

<a id="packet-u05"></a>

### U05 · Deliver live review and response cards in Activity

Panels 15, 41, 42. Add typed inbox operations and adapters, cards, badge and deep-link handling, author-only response and report. Reuse attention invalidation and guard session changes, app resume and cached navigation. Expose fresh review entry to U06.

**Acceptance** — Inject hidden → visible → hidden events. Assert card and count consistency, no stale quote in semantics or restored UI, generic response access failure and focus fallback in browser. Preserve unrelated Activity items.

`scripts/run_tests.sh client-files test/statement_search/u05_activity_test.dart`

Additional evidence commands

- `scripts/run_client_integration_web_local.sh --browser-dimension 375x667 integration_test/statement_search_activity_test.dart`

<a id="packet-u06"></a>

### U06 · Approve or decline with an optional return note

Panels 16, 37, 40, 49, 50. Implement full revision review, related link and disclosure including connected apps. Add collapsed optional note editor, explicit confirmation with note and direct decisions without one. Back retains edits and Done never sends.

**Acceptance** — Exercise approve and decline with/without note, double tap, rejection after revision change, stale access and closing without action. Real keyboard, 200% text, RU phone, report and restored focus in browser. Never approve from a snippet.

`scripts/run_tests.sh client-files test/statement_search/u06_review_test.dart`

Additional evidence commands

- `scripts/run_client_integration_web_local.sh --browser-dimension 375x667 integration_test/statement_search_review_test.dart`

<a id="packet-u07"></a>

### U07 · Prompt collaborators after closure

Panels 17, 18, 44. Compose TenturaAvatarStack and visible collaborator picker with Give feedback, Later, Undo and Dismiss. Reuse composer and progress state. Close leaves snooze unchanged. Keep trust and settlement actions independent.

**Acceptance** — Real transport tests for one, many and zero visible collaborators, overflow counts, hidden peer on return, partial completion, cross-device snooze and repeated actions. Verify wrapping under RU text.

`scripts/run_tests.sh client-files test/statement_search/u07_feedback_test.dart`

<a id="packet-u08"></a>

### U08 · Preserve invitation setup and capability prompt

Panels 15 and 20. Keep prominent invitation capability question, private naming and Skip. Replace tag batch/setup flows with direct statement authoring. Keep the digest out of this packet.

**Acceptance** — Show accepted invitation without shared Requests. Skip never changes acceptance. Verify stale links, post-submission return and no old batch prompts. Test localization and private naming. No real invitations or mail.

`scripts/run_tests.sh client-files test/statement_search/u08_invitation_test.dart`

<a id="packet-u13"></a>

### U13 · Add opt-in statement digest toggle

Panel 21. Integrate the optional preference and localized explanation into notification settings. Respect global Off and the weekly limit. Preserve other digest choices. Own associated preference guide changes.

**Acceptance** — Render the real preference response, exercise both Off states, persistence and failed writes. No implied delivery when disabled. No email preview on settings screen.

`scripts/run_tests.sh client-files test/statement_search/u13_notifications_test.dart`

<a id="packet-u09"></a>

### U09 · Consume unified search and handle invalidation

Panels 01, 05–07, 46. Extend constellation Field search operations, domain and cubit with grouped identities, match text/ranges, typed availability and stable cursors. Wire text results to real states. Preserve legacy name and title lookups.

**Acceptance** — Real transport through rendered groups for NL/EN/RU, name-only and content-only, model off, weak and empty results. Ignore stale asynchronous pages, remove vanished attribution, recompute order and clear on logout.

`scripts/run_tests.sh client-files test/statement_search/u09_search_groups_test.dart`

<a id="packet-u10"></a>

### U10 · Integrate Field map, previews and directory

Panels 01–04, 36, 47, 48. Share search across map, text and tag views. Remove capability filters, persisted values and label chips. Add only curved Back to results to search arrivals. Directory loses only chips. Preserve camera, spatial filters and personal tags. Own Field markers and labels. Test the rail breaks around 600 and 840 logical pixels.

**Acceptance** — Test hidden/off-map reveal, focus and scroll restoration, literal highlights and accessible attributed actions. Browser-check system Back, Escape, Enter, touch, rail and pane resize at compact, medium and wide widths. No implicit pin or reveal.

`scripts/run_tests.sh client-files test/statement_search/u10_map_test.dart`

Additional evidence commands

- `scripts/run_client_integration_web_local.sh --browser-dimension 375x667 integration_test/statement_search_map_test.dart`
- `scripts/run_client_integration_web_local.sh --browser-dimension 660x900 integration_test/statement_search_map_test.dart`
- `scripts/run_client_integration_web_local.sh --browser-dimension 1280x900 integration_test/statement_search_map_test.dart`

<a id="packet-u11"></a>

### U11 · Replace Forward sorting and evidence

Panels 29–30, 32. Replace ForwardState overlap ranking and forward_candidate_context with editable Request query, attributed context and explicit selection. Keep raw name search and non-Request modes, including composer drafts. Purge explanations separately from selections.

**Acceptance** — Transport tests show no preselection, query edits independent of Request text, deduplication, ordinary bond-only choices and timeout fallback. When evidence disappears, clear cached explanations from the context model. Existing Post picker ordering and availability survive.

`scripts/run_tests.sh client-files test/statement_search/u11_suggestions_test.dart`

<a id="packet-r01"></a>

### R01 · Persist visual hero choices independent of taxonomy

Add nullable validated icon and color IDs to Request and Post creation, updates and reads with additive migration and schema. Cover copy, nested and draft paths. Keep uploaded photo priority and stable fallback for legacy records. No impact on map or ranking. Use mutation_beacon.dart and mutation_beacon_hierarchy.dart for visual IDs. R00 owns tag omission.

**Acceptance** — Real GQL PG create/update for each kind, invalid IDs, unauthorized edits and photo removal. Dropping legacy slugs later leaves independent choices intact. Add MCP fields, scope tests and coverage for visual parity.

`scripts/run_tests.sh server-files test/statement_search/r01_hero_api_pg_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart'`

<a id="packet-r02"></a>

### R02 · Replace Request needs with independent cover controls

Panels 22–23. Adapt beacon_create forms, CoverSymbolSheet and Post editor, draft storage and GQL mappings. Remove needs validation and primary picker. Keep accessible named icon and color choices, preview and reset. Strip old draft keys on restore.

**Acceptance** — Render create/edit/copy/child/Post-derived drafts without taxonomy. Round-trip icon, color, override photo and remove photo. Verify validation with no capability, screen-reader names and EN/RU.

`scripts/run_tests.sh client-files test/statement_search/r02_covers_test.dart`

<a id="packet-r03"></a>

### R03 · Clean up shared Request presentation

Panels 24–25. Remove requirement strips from cards, identity tiles, headers, drafts, nested previews, graph and Watching. Use hero choice only on placeholders. Keep availability, photos, status, unread and routing. Own Watching strips. Field markers belong to U10.

**Acceptance** — Structural tests cover full and compact cards, nested inaccessible parent, tombstone, restored draft, graph default and photo override. No leftover gaps, category cues or action shifts at phone width.

`scripts/run_tests.sh client-files test/statement_search/r03_cards_test.dart`

<a id="packet-u12"></a>

### U12 · Review recipients and preserve ordinary forwarding

Panels 31–33, 38, 45. Persistent selected list and per-person note editor, confirmation with current disclosure, selected Request for fixed recipient. Remove taxonomy reasons from outgoing and incoming forward cards, rejected history and compact forward cards.

**Acceptance** — Select Alex, filter to Dina, inspect/remove Alex, cancel note, confirm exact recipients. Saving never sends. Reject stale eligibility, disclose named history and verify delivered Request plus intended note only. Browser-check keyboard and recipient changes. Verify U11 hover, focus and open sheet clear on evidence loss.

`scripts/run_tests.sh client-files test/statement_search/u12_recipients_test.dart`

Additional evidence commands

- `scripts/run_client_integration_web_local.sh --browser-dimension 375x667 integration_test/statement_search_recipients_test.dart`

<a id="packet-r04"></a>

### R04 · Retire help taxonomy from participation and closure

Panels 26–28, 39. Remove inferred types, offer chips, commitment tags and attribution choices from beacon_view, beacon_threads, timeline and closure. Preserve offer text, commitments, participant status, personal TagSuggestionCard, outcomes and evaluation. Own timeline chips. Preserve help_tag_visibility_notice for U12 until its last consumer is removed.

**Acceptance** — Real offer → commitment → close fixtures with no help slugs or automatic statement. Preserve Questions isolation, privacy, completion and trust actions. Check helper and author messages plus stale legacy history.

`scripts/run_tests.sh client-files test/statement_search/r04_participation_test.dart`

<a id="packet-r05"></a>

### R05 · Remove private capability entry on contacts and imports

Panel 34. Delete private capability fields from phantoms, contact create/edit/import/claim UI and local storage. Explain ignored obsolete columns. Preserve private names, contact tags, notes and invitation flows. Never seed statements.

**Acceptance** — Restore old local records and bulk import with mixed columns. Verify sanitized payload, claim and logout/cache purge, preserved ordinary tags and notes, no automatic invitation or statement.

`scripts/run_tests.sh client-files test/statement_search/r05_contacts_test.dart`

<a id="packet-i01"></a>

### I01 · Build the native library in existing server pipelines

Update scripts/ci_changes.py, pipeline.yml, Dockerfile.runtime, local Dockerfile.server and ignore rules. Stage locked native outputs alongside Dart AOT in the existing server image. Exclude all weights even from build contexts. Keep disabled local testing independent of native tooling. Include scripts/test_ci_changes.py. Extend I00 selection for final server artifacts.

**Acceptance** — Repo-files selection tests for Rust, ABI, weights manifest and unrelated changes. Build final runtime locally, inspect layers and symbols, run disabled without files and enabled with read-only mount under UID 33. Verify runtime base compatibility and no extra image publication.

`scripts/run_tests.sh server-files test/statement_search/i01_runtime_image_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- python3 scripts/test_ci_changes.py`
- `scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/runtime_image.sh`

<a id="packet-i02"></a>

### I02 · Provision verified external model bundles

Extend deploy.sh and Compose for dev and prod with flag, pinned manifest path, checksum/size checks, immutable atomic staging, read-only bind and release digest. Handle offline reuse, abort before replacement, retention and rollback. No startup downloads or public model exposure. Use compose.dev.yaml and compose.prod.yaml, including existing operator overrides. Keep the dev disabled path free of mounts. Require a temporary-root sentinel and stub external commands before exercising deploy paths. Tests must refuse any live path or endpoint.

**Acceptance** — Run repo-files tests and isolated temp deployment with fake fetch for cold, corrupt, reused, interrupted and model-only swaps. Check compose config on/off, old bundle recovery, UID access and no pruning of active versions. Never invoke a live deploy.

`scripts/run_tests.sh server-files test/statement_search/i02_provisioning_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/provisioning.sh`

<a id="packet-i03"></a>

### I03 · Run enabled and disabled runtime gates in CI

Wire pipeline selection to mounted real-model reference suite and fake tests. Verify artifact provenance, immutable cache by digest, AOT API latency/health, native abort fallback and model-only rollback with catch-up. Separate ordinary tests from heavyweight release suite. Use a trusted read-only artifact source pinned in N01 and require a deploy-free validation workflow. Prove ordinary PR selectors never publish. A missing bundle cannot be reported as success. Finish against a trusted offline bundle. Distribution approval remains a release gate.

**Acceptance** — CI selection and workflow tests exercise model-only, native-only and unrelated changes. Isolated AOT smoke returns keyword results after forced timeout. Reject corrupt bundle, incompatible ABI, leaked weights or broken disabled startup. Record reproducible commands.

`scripts/run_tests.sh server-files test/statement_search/i03_runtime_ci_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- python3 scripts/test_ci_changes.py`
- `scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/runtime_ci.sh`

<a id="packet-x01"></a>

### X01 · Detach final client consumers and schema documents

Audit A01 inventory. Remove remaining legacy client GQL operations, ports, DI, evidence widgets, palette dependencies and stale translations. Upgrade caches and redirects. Refresh generated artifacts via tools and replace legacy assertions with equivalent new behavior checks. Bound to the specific residual items in A01. Individual surface owners retire their own assertions and fixtures first. No catch-all UI rewrites. Remove help_tag_visibility_notice after R04 and U12 detach both consumers.

**Acceptance** — Regenerate from a clean tree. Client references no retired fields or capability-only storage. Repository scan fails on reintroduced usage. Verify cold upgrade with old drafts, deep links, contact notes and unchanged RoomCapabilities.

`scripts/run_tests.sh client-files test/statement_search/x01_client_removal_test.dart`

<a id="packet-x02"></a>

### X02 · Detach Request and cooperation evidence producers

Remove capability writes from create/edit, offers, participants, commitments, forwarding and closure transactions, including retries, activity payloads and background reconciliation. Keep compatibility inputs inert until X05. Preserve unrelated state. Trace beacon_case, help_offer_case, forward_case and closure_finalize_case including DB-side triggers.

**Acceptance** — PG full Request lifecycle retains offers, direct notes, evaluations, trust effects and prompts. No events, tag hints, projections or inferred statements. Duplicate closure and withdrawal remain safe.

`scripts/run_tests.sh server-files test/statement_search/x02_evidence_writes_pg_test.dart`

<a id="packet-x03"></a>

### X03 · Stop private label writes and invitation seeding

Remove private labels and inferred prompts from backend person, phantom, imports, invitation, claims and exports. Preserve ordinary private notes, names, personal tags and ledgers. Ignore and drop retained legacy capability inputs until removal and close old write paths including direct role access.

**Acceptance** — PG tests cover bulk, retry, claim, accepted invite, old input and hidden users. No stored, published or exported legacy capability text. Verify acceptance prompt remains available. Keep existing APIs buildable until removal.

`scripts/run_tests.sh server-files test/statement_search/x03_private_writes_pg_test.dart`

<a id="packet-x04"></a>

### X04 · Retire legacy MCP operations and payload fields

Remove taxonomy tools, aliases, help reasons, prompts, import fields and agent knowledge writes in production registry. Preserve unrelated agent grants and notes. Update removals, schemas, docs, coverage and tool eval fixtures using A01 inventory.

**Acceptance** — Run real MCP parity, full and reduced grant tools/list, legacy-name refusal and valid replacement journeys. Snapshot diff contains reviewed changes only. No fallback through generic writes or history.

`scripts/run_tests.sh server-files test/statement_search/x04_retired_tools_pg_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart'`

<a id="packet-x05"></a>

### X05 · Remove obsolete GraphQL and server read contracts

Remove retired GraphQL queries and mutations, slug inputs, reasons and evidence fields, attention mappings, old ForwardBand and routing calls. Refresh client schema via codegen. Remove dead transport tests while retaining unrelated coverage and parity checks.

**Acceptance** — PG introspection and old-operation probes prove no legacy field remains. Current generated client compiles, new operations and MCP parity succeed. Re-run Request, Activity and Field baseline transport tests. Replay old startup documents behind a simulated release floor. Verify the supported upgrade response before legacy operation dispatch.

`scripts/run_tests.sh server-files test/statement_search/x05_retired_schema_pg_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart'`
- `scripts/run_tests.sh client-gates`
- `scripts/run_tests.sh client-affected`

<a id="packet-x06"></a>

### X06 · Retire legacy engine and background work

Remove evidence cells, projection jobs, expiry workers, routing mutes, telemetry, taxonomy validation and unused repositories/ports. Detach registrations and scheduled jobs safely before schema drop. Keep historical migration code runnable and unrelated attention policies intact.

**Acceptance** — Worker boot and PG lifecycle exercise no retired SQL or writes. Fresh migration replay still works. Inventory scan includes background paths and generated registrations. Preserve independent trust updates and ordinary contact tags.

`scripts/run_tests.sh server-files test/statement_search/x06_engine_removal_pg_test.dart`

<a id="packet-x07"></a>

### X07 · Drop obsolete schema in a forward migration

Remove dependent grants, views, functions, triggers, columns, indexes and legacy tables in dependency order. Update Drift, Hasura metadata, seeds and disposable templates. Zero migrated statements. Never edit old migrations. Provide restricted backup and restore checks in disposable fixtures only.

**Acceptance** — Upgrade a populated old fixture and install fresh. Compare retained parent counts and representative content/ACLs. Confirm absence of legacy rows, privileges and metadata errors. No notes, statements or trust edges synthesized. Restore an isolated backup and recheck. Measure upgrade and backfill against the operator’s row-count estimate.

`scripts/run_tests.sh server-files test/statement_search/x07_legacy_drop_pg_test.dart`

<a id="packet-v01"></a>

### V01 · Prove cross-surface revocation with real accounts

Extend V00 multi-account privacy harness for API, MCP, realtime, badges, reviews and both ranking paths. Add a cross-transport disclosure comparator with negative controls. Route implementation defects to their owning packet. Compare hidden evidence against physically absent fixtures.

**Acceptance** — Run PG and serial MeritRank visibility transitions with A, B, C, D. Include search open during withdrawal, stale page, cold restore, active bond and blocks. No stale score, rank, counts, attribution or notifications. Compare keyword-only, semantic-only and combined paths in Field and Forward using a test-only mode selector.

`scripts/run_tests.sh server-files test/statement_search/v01_disclosure_pg_test.dart`

Additional evidence commands

- `scripts/run_tests.sh server-files test/statement_search/v01_disclosure_mr_pg_test.dart`

<a id="packet-v02"></a>

### V02 · Exercise the integrated client under navigation and resize

Build the integration_test/statement_search_test.dart browser journey and fix cross-surface state restoration across Activity, review, profile, map and Forward. Cover panels 36–50 including consent, keyboard, touch, modal focus and async revocation. Keep tests seeded locally. Check 599/600 and 839/840 boundaries, reduced motion and 48 dp targets. Own an executable focus/resize helper and structural checks for its contract, plus the browser journey.

**Acceptance** — Run the real local web runner at 375×667 RU and EN, 660 and desktop with dark mode, large text and Dutch content. Assert selection, stale draft clearing, focus fallback, authorization and exact send on disposable users only. Structural regression suite covers adaptive boundaries. Exercise the V01 revocation flow through the browser.

`scripts/run_tests.sh client-files test/statement_search/v02_adaptive_test.dart`

Additional evidence commands

- `scripts/run_client_integration_web_local.sh --browser-dimension 375x667 integration_test/statement_search_test.dart`
- `scripts/run_client_integration_web_local.sh --browser-dimension 660x900 integration_test/statement_search_test.dart`
- `scripts/run_client_integration_web_local.sh --browser-dimension 1280x900 integration_test/statement_search_test.dart`

<a id="packet-v03"></a>

### V03 · Evaluate multilingual retrieval and define release evidence

Build a reproducible offline evaluation harness with small consent-safe fixtures, score exports stripped of identifiers, fixed context, query classes and blinded judgments. Compare keyword, centered semantic and fused top results. Record baseline and pass/fail criteria against A01. Include Request-derived long and multi-skill queries. Use a separately consented offline corpus, outside Git, restricted to evaluators and deleted on agreed expiry. Recalibrate only on held-out evidence and rerun before signoff.

**Acceptance** — Verify deterministic ranking fixtures and CPU parity across EN/RU/NL, mixed queries, no evidence, rare identifiers, spam and duplicates. Separate coverage from ranking errors. Record memory and p95 on reference host. Never fabricate consented pilot evidence. Product signoff belongs to release. Evaluate separate uncentered Request and Post classes, including root-only Posts.

`scripts/run_tests.sh server-files test/statement_search/v03_relevance_test.dart`

Additional evidence commands

- `scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/relevance.sh`

<a id="packet-v04"></a>

### V04 · Publish final vocabulary, privacy and migration guidance

Update ADRs 0001/0012 by superseding links, product guides, legal/privacy copy, MCP guides and operational documentation. Document approvals, agent access, response confidentiality, link scope, expiry, removed data and backup retention. Add a repo-files consistency check.

**Acceptance** — Prove no active guide recommends legacy fields. Match live schema and fixtures, check links and terminology in EN/RU. Verify the legal-page pipeline and coverage guide. No legal signoff claims or user messaging.

`scripts/run_tests.sh server-files test/statement_search/v04_guidance_test.dart`

Additional evidence commands

- `bash scripts/check-user-facing-terminology.sh`
- `scripts/check-client-l10n.sh`

<a id="packet-v05"></a>

### V05 · Rehearse one coordinated cutover and release gates

Add offline rehearsal automation and runbook. Parameterize the rehearsal floor using a disposable override. The operator sets kDefaultMinClientVersion to the exact push-time version in the release batch. Validate backup identity, pause jobs, migrate, apply metadata, mount, reindex, smoke and reopen order. Include pre-reopen restore versus post-write forward repair. Replay A01 startup fixtures and run a packaged old client against the disposable deployment with the same temp-root safeguards as I02. Verify ENV override cannot leave incompatible clients admitted.

**Acceptance** — Run a disposable populated upgrade and clean install, reject an old client with an upgrade screen, exercise disabled and enabled search, author/review/revoke/Forward and rollback. Record exact gates and blockers. Never push, change live data or deploy. Operator release checklist remains separate.

`scripts/run_tests.sh server-files test/statement_search/v05_rehearsal_pg_test.dart`

Additional evidence commands

- `scripts/run_tests.sh client-gates`
- `scripts/run_tests.sh client-affected`
- `scripts/run_with_test_cleanup.sh -- bash scripts/statement_search/rehearsal.sh`
