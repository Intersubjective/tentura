# Tentura documentation index

Short pointers for agents — read only what your task needs.

## Layout

| Folder | Contents |
|--------|----------|
| `docs/` (root) | Living product/eng specs and runbooks |
| [`features/`](features/) | User-facing feature specs |
| [`adr/`](adr/) | Architecture decision records |
| [`plans/`](plans/) | Active implementation plans, journals, and QA issue anamneses |
| [`audits/`](audits/) | QA audits, analyses, UX reviews, readiness reports |
| [`design/`](design/) | System design and trust architecture specs |
| [`performance/`](performance/) | Database pipeline, lane-hold, and SQL performance measurements |
| [`perf/`](perf/) | Micro-benchmarks and query pool performance benchmarks |
| [`ui-review/`](ui-review/) | Visual UI review snapshots and flow comparison screenshots |
| [`archive/plans/`](archive/plans/) | Done / superseded / historical plans |
| [`archive/journals/`](archive/journals/) | Journals for archived plan work |

## Product north star

| Doc | Read when |
|-----|-----------|
| [`Tentura_current_status_quo.md`](Tentura_current_status_quo.md) | Orientation on shipped product direction, axioms, inbox/My Work model |
| [`beacon-evaluation-principles.md`](beacon-evaluation-principles.md) | Closure reviews, evaluation eligibility, contest safeguards |
| [`beacon-status-line-rationale.md`](beacon-status-line-rationale.md) | STATUS/NOW/YOU rows, coordination phase copy theory |
| [`before-response-terminal-tombstone.md`](before-response-terminal-tombstone.md) | Terminal inbox rows when user never triaged |
| [`watching-mechanism.md`](watching-mechanism.md) | Watching vs Needs me / Not for me / My Work |
| [`invite-signup-landing-flow.md`](invite-signup-landing-flow.md) | Landing, WASM, native invite/signup routing (implemented) |
| [`known-issues.md`](known-issues.md) | Tracked product and web test suite gaps |

## Feature specs (user-facing)

| Doc | Read when |
|-----|-----------|
| [`features/beacon_room.md`](features/beacon_room.md) | Request & discussion product spec: NOW / Chat / People tabs, General-only discussion (semantic item threads retired/historical), admission, Who'll take it?, read receipts |
| [`features/beacon_questions.md`](features/beacon_questions.md) | Request Questions («Вопросы»): asking the author before offering help; the one audience policy |
| [`features/constellation.md`](features/constellation.md) | Constellation map/text field, discoverability, personal pins, filters, and limitations |
| [`features/request-attention.md`](features/request-attention.md) | **Request attention contract**: one primary surface, obligations vs optional updates, read/clear/settle, the clearing ritual, indicator formulas — read before touching My desk / For you |
| [`features/request-change-events.md`](features/request-change-events.md) | Request change events on discussions (who did what on a Request) |
| [`features/user-block.md`](features/user-block.md) | User blocking: symmetric viewer-scoped hide, discovery filters, and entry-point write gates |
| [`features/new-stuff-indicators.md`](features/new-stuff-indicators.md) | Retired client-side marker mechanism; superseded by `features/request-attention.md` — kept for history |
| [`features/trust_edges.md`](features/trust_edges.md) | Per-context trust source edges, effective projection, MeritRank publish |
| [`features/mutual-friends.md`](features/mutual-friends.md) | Mutual-friends query on profiles / invite accept |

## Active plans

| Doc | Read when |
|-----|-----------|
| [`plans/issue-235-constellation-interactive-architecture.md`](plans/issue-235-constellation-interactive-architecture.md) · [`plan`](plans/issue-235-constellation-interactive-implementation-plan.md) · [`journal`](plans/issue-235-constellation-interactive-journal.md) | Interactive constellation (#235) |
| [`plans/constellation-edge-semantics.md`](plans/constellation-edge-semantics.md) | Constellation architecture: ego-centred map of the reachable field of active requests — widened symmetric discoverability read wall, two-tier path algorithm (§5, `ALG-*` clauses), normative for product decisions D1–D17 and UX1–UX10 |
| [`plans/constellation-implementation-plan.md`](plans/constellation-implementation-plan.md) | Constellation execution plan: 21 ordered units, frozen contracts (§0), migrations m0160–m0163 — mechanical implementation complete; pending overseer UX acceptance (UX9); see [`constellation-implementation-journal.md`](plans/constellation-implementation-journal.md) |
| [`plans/constellation-pinning-plan.md`](plans/constellation-pinning-plan.md) | Constellation pinning: account-owned person/request placement, private realtime convergence, Map/Text controls, and release gates; repository activation is ready for coordinated deployment |
| [`plans/nested-requests-implementation-journal.md`](plans/nested-requests-implementation-journal.md) | Nested requests replacing ask/promise/blocker item threads; General-only product with retained (`DORMANT(item-threads)`) backend thread machinery — **implemented**; the standalone architecture doc was never committed, so the journal + implementation plan are the record |
| [`plans/nested-requests-implementation-plan.md`](plans/nested-requests-implementation-plan.md) | Detailed nested-request execution plan: adopted visibility/notice defaults, domain/API/storage contracts, 16 ordered tasks, retirement and verification gates — implemented; see [`nested-requests-implementation-journal.md`](plans/nested-requests-implementation-journal.md) for acceptance evidence |
| [`plans/availability-request-receptiveness-implementation-journal.md`](plans/availability-request-receptiveness-implementation-journal.md) | Availability / request-receptiveness signal (profile + Forward) — implementation journal (the architecture and review documents it cites were never committed) |
| [`plans/issue-110-forward-explicit-implementation-journal.md`](plans/issue-110-forward-explicit-implementation-journal.md) | Explicit forwarding UX (#110): note coverage, stay-on-send, Watching confirm, `allowsForward` gate — implementation journal (architecture doc never committed) |
| [`plans/issue-97-invite-identity-plan.md`](plans/issue-97-invite-identity-plan.md) | Invite identity + canonical name (#97) — private nickname, dual-purpose People invite, Updates origin |
| [`plans/request-centric-attention-plan.md`](plans/request-centric-attention-plan.md) | Request-centric attention execution plan (rev 3): clearing ritual, obligation lifecycle, sweep, 19 ordered units — product contract lives in [`features/request-attention.md`](features/request-attention.md) |
| [`plans/request-centric-attention-implementation-plan.md`](plans/request-centric-attention-implementation-plan.md) | Executable manifest for the above: frozen names (§0), executor rules (§1), units U01–U19 with acceptance and gates — U01 complete, see [journal](plans/request-centric-attention-implementation-journal.md) |
| [`plans/post-and-constellation-composer-plan.md`](plans/post-and-constellation-composer-plan.md) · [`post-implementation-steps.md`](plans/post-implementation-steps.md) | Post (`beacon.kind = 1`) + Constellation map composer — **shipped** (release step V: flag on); contract summarised in `Tentura_current_status_quo.md` §3–4. Companions: [`post-ux-mockups.md`](plans/post-ux-mockups.md), [`post-request-closure-social-design.md`](plans/post-request-closure-social-design.md) |
| [`plans/episode-closure-architecture.md`](plans/episode-closure-architecture.md) · [`episode-closure-implementation-plan.md`](plans/episode-closure-implementation-plan.md) | Episode closure (closure schema m0203+, `features/closure`, closure GraphQL) — code is in `main`; the plan headers still read "draft", treat the code and `docs/beacon-evaluation-principles.md` as authoritative |
| [`plans/work-activity-redesign-plan.md`](plans/work-activity-redesign-plan.md) | My desk vs Activity split — shipped; cited by `CONTEXT.md` |
| [`plans/noisy-contact-sanctions-design.md`](plans/noisy-contact-sanctions-design.md) · [`journal`](plans/noisy-contact-sanctions-journal.md) | Noisy-contact sanctions — merged, **off by default** |
| [`plans/user-block-design.md`](plans/user-block-design.md) · [`journal`](plans/user-block-implementation-journal.md) | User block — implemented; feature spec: [`features/user-block.md`](features/user-block.md) |
| [`plans/beacon-cross-screen-invalidation-refactor.md`](plans/beacon-cross-screen-invalidation-refactor.md) | Sync My Work/Inbox after local room mutations |
| [`plans/beacon-location-google-maps-plan.md`](plans/beacon-location-google-maps-plan.md) | Google Maps picker + external Maps hand-off |
| [`plans/google-maps-server-proxy-plan.md`](plans/google-maps-server-proxy-plan.md) | Server-side Geocoding/Places proxy |
| [`plans/profile-request-routing-plan.md`](plans/profile-request-routing-plan.md) | Profile → request-routing surface (issue #83) |
| [`plans/web-tab-unread-indicator-plan.md`](plans/web-tab-unread-indicator-plan.md) | Web tab unread indicator — accepted; external browser/PWA manual validation pending |
| [`notification-attention-convergence-plan.md`](notification-attention-convergence-plan.md) | Single receipt-creation path and notification outbox convergence plan |

## Audits and analyses

| Doc | Read when |
|-----|-----------|
| [`audits/beacon-detail-qa-audit.md`](audits/beacon-detail-qa-audit.md) | Beacon detail coordination QA matrix |
| [`audits/room-coordination-audit.md`](audits/room-coordination-audit.md) | Room vs generic-chat architecture audit |
| [`audits/beacon-visibility-analysis.md`](audits/beacon-visibility-analysis.md) | Visibility QA traps and READ/REACH remediation |
| [`audits/beacon-location-ux-review.md`](audits/beacon-location-ux-review.md) | Location UX vs pick/label/map/directions goals |
| [`audits/responsive-design-audit.md`](audits/responsive-design-audit.md) | Responsive layout audit + residual backlog |
| [`audits/desktop-adaptive-readiness-report.md`](audits/desktop-adaptive-readiness-report.md) | Desktop/adaptive readiness snapshot |
| [`audits/staging-invite-forward-qa-audit.md`](audits/staging-invite-forward-qa-audit.md) | Staging invite/forward E2E QA |
| [`audits/staging-invite-forward-qa-audit-supplement.md`](audits/staging-invite-forward-qa-audit-supplement.md) | Delta findings for the staging QA session |
| [`audits/local-playwright-screen-tree.md`](audits/local-playwright-screen-tree.md) | Local Playwright screen-coverage checklist |
| [`audits/post-event-feedback-social-theory-analysis-2026-09-19.md`](audits/post-event-feedback-social-theory-analysis-2026-09-19.md) | Social theory and institution design for post-action feedback in Tentura |
| [`audits/ux-audit-2026-09-27.md`](audits/ux-audit-2026-09-27.md) | Multi-surface UX audit: navigation, cards, desktop split, and form flows |

## Engineering / ADRs / inventories

| Doc | Read when |
|-----|-----------|
| [`beacon-visibility-matrix.md`](beacon-visibility-matrix.md) | Who can see / open / forward a beacon |
| [`tentura-design-system.md`](tentura-design-system.md) | Flutter UI tokens, typography, layout, M3 patterns |
| [`beacon-ontology-icon-mapping.md`](beacon-ontology-icon-mapping.md) | Ontology leaf → `Icons.*_rounded` catalog |
| [`client-ui-inventory.md`](client-ui-inventory.md) | Screens, routes, dialogs — **regenerate before trusting** |
| [`test-audit.md`](test-audit.md) | Test-suite redundancy / slowness audit, tooling (`scripts/test_audit/`), review queue, policy for new tests |
| [`test-coverage-misses.md`](test-coverage-misses.md) | Historical COV-* backlog (closed 2026-06) — not a todo list |
| [`testing-resource-profile.md`](testing-resource-profile.md) | Local and agent test-run resource profile and execution policy |
| [`realtime-sync-operations.md`](realtime-sync-operations.md) | Realtime contract, dashboards/log queries, alerts |
| [`local-integration-tests.md`](local-integration-tests.md) | Local integration test harness |
| [`production-deploy.md`](production-deploy.md) | Production deploy runbook |
| [`qa-push-testing.md`](qa-push-testing.md) | Push notification QA |
| [`relationship-states.md`](relationship-states.md) | Relationship state vocabulary |
| [`contracts/realtime-entity-contract.json`](contracts/realtime-entity-contract.json) | Machine-checked realtime wire/projection manifest |
| [`adr/0001-capability-event-storage.md`](adr/0001-capability-event-storage.md) | Private capability events, derived reads — superseded |
| [`adr/0002-root-session-routing.md`](adr/0002-root-session-routing.md) | `/` cookie routing, landing vs WASM |
| [`adr/0003-settings-credential-linking.md`](adr/0003-settings-credential-linking.md) | Settings credential linking |
| [`adr/0004-beacon-lineage-fork.md`](adr/0004-beacon-lineage-fork.md) | `beaconFork`, lineage forward suggestions |
| [`adr/0005-unified-avatar-system.md`](adr/0005-unified-avatar-system.md) | Avatar system |
| [`adr/0006-client-sentry-observability.md`](adr/0006-client-sentry-observability.md) | Client Sentry (WASM) |
| [`adr/0007-server-sentry-observability.md`](adr/0007-server-sentry-observability.md) | Server Sentry |
| [`adr/0008-beacon-visibility-and-invite-sharing.md`](adr/0008-beacon-visibility-and-invite-sharing.md) | Relationship-scoped visibility, beacon invites |
| [`adr/0009-landing-sentry-observability.md`](adr/0009-landing-sentry-observability.md) | Landing funnel Sentry |
| [`adr/0010-attention-receipt-extension.md`](adr/0010-attention-receipt-extension.md) | Attention receipts / Updates outbox extension |
| [`adr/0011-attention-durable-topology.md`](adr/0011-attention-durable-topology.md) | Durable attention topology (T-20) |
| [`adr/0012-subjective-help-tag-evidence.md`](adr/0012-subjective-help-tag-evidence.md) | Subjective help-tag evidence (D1–D24, plan §3 deviations) — superseded |
| [`adr/0013-item-thread-plumbing-kept-dormant.md`](adr/0013-item-thread-plumbing-kept-dormant.md) | Dormant item-thread plumbing kept for revival; Questions lobby reuse |

**Root vocabulary:** [`../CONTEXT.md`](../CONTEXT.md) · **Agent entry:** [`../AGENTS.md`](../AGENTS.md) · **Dev conventions:** [`../DEV_GUIDELINES.md`](../DEV_GUIDELINES.md)

## Archive

Done and superseded plans live under [`archive/plans/`](archive/plans/) (e.g. commitment-truth rework, Updates tab, adaptive router, issue 73, room split, invite genealogy graph reuse, hidden-neighbor counters, topbar unification, superseded reverse-geocoding). Companion journals under [`archive/journals/`](archive/journals/). Do not implement archived plans without checking for a newer active plan.

## Maintenance

- `plans/` also holds many journals, reviews and older plans that are not individually indexed above; a plan header saying "draft" does **not** mean unimplemented — verify against code before trusting it, and move finished ones to the archive when you touch them.
- New implementation plans go in [`plans/`](plans/). When done or superseded, move to [`archive/plans/`](archive/plans/), update this index, and fix inbound path citations.
- QA/analysis/review snapshots go in [`audits/`](audits/).
- Prefer this index + status quo over grep hits for retired paths in old branches.
- Legacy term drift check: `scripts/check-doc-drift.sh` (Registry tab, Overview tab, `coordination_status`, `beacon.state`, ChatNews, `beacon_blocker`).
- User-facing terminology: `scripts/check-user-facing-terminology.sh` (Request/discussion vs internal Beacon/room).
- After large UI refactors: refresh [`client-ui-inventory.md`](client-ui-inventory.md); verify home tab order (My Work default), request detail tabs (NOW / Chat / People).
