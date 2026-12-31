# Implementation review record

[Current packets and tracker IDs](capability-alloy.md) · [Product contract](capability-statement-search.md)

Claude Fable 5.2 reviewed the complete initial 56-task proposal and then the revised 65-task proposal. These are design reviews of the packet texts and graph. The draft key names in the reports are historical. The linked implementation plan and actual Beads entries carry the resulting decisions.

## Resolution of the first review

- **Independent paths** — L00 extracts lexical analysis. L04 serves keyword results with the fake or disabled encoder. L06 joins live inference. I00 introduces early native CI. V06 measures before expanding the runtime. Neither model delivery nor optional email gates the core lexical API.
- **Scope** — D09 separates response delivery. R00 owns compatibility before switching clients. U00 establishes the browser fixture. D08 and U13 own the digest. V00 gives the shared multi-account slice an early home. N05 keeps one generation mechanism across source types. Reassess at a tested boundary if the source audit shows separate ownership.
- **Privacy** — Remove outcome-specific throttling. Apply uniform expiry and receipts. Check restricted data, erasure, reports and all vector generations. Make agent-initiated consent route to first-party review. This is a proposed pilot restriction to review with the owner.
- **Proof** — Add concrete browser, MR, parity, native and rehearsal commands. The local server-files implementation handles repo-files and routes mr suites serially. The baseline image, deployment and version checks use the repository workflow and an isolated rehearsal, with the actual floor selected at release.
- **Human input** — Use a deferred activation hold and explicit release checklist instead of a human-only TDD task. Agents propose testable defaults. The product owner retains policy, corpus consent, licensing and release decisions. No automatic release is authorized.

## Resolution of the second review

- L03 now depends on L00 alone. L04 explicitly consumes L01. V06 fails on exceeded resource budgets and I00 owns an actual target-base probe. A01 records inputs and selection evidence. The integration owner provisions the old build, tools and offline assets.
- Each task carries the binding rules, test policy, product sections and concrete commands. U10 exercises three widths. U12 owns the browser-only U11 claims. D04 owns submission retries. V02 owns the integrated browser flow. D08 and U13 own all optional digest assertions and documentation.
- L03, N05 and V03 distinguish content from centered statements. L06 and V01 exercise the three retrieval modes in both surfaces. X01 owns the last shared disclosure widget. R00 alone validates legacy input omission. R05 and U07 move to complex.
- The dependency summary reports one example among tied longest paths. The review below predates these fixes. No third-party approval of the amended graph is implied.

## Pass 1

## Adversarial review: Alloy plan for attributed statements

**Verdict: not ready to enter.** The graph arithmetic holds: I recounted 56 children, 94 edges, 47 complex / 9 medium and the 20-task chain, and all 50 panels have an owner. The defects are structural:

- the keyword path waits on native work;
- the one optional feature sits on the core path;
- many acceptance lines cannot be run by the listed command;
- the plan introduces two privacy oracles the contract forbids.

**Basis.** I read `capability-alloy.md` in full, plus the product contract, UI inventory and searchexp design. I did not see the repository, `AGENTS.md`, the HTML gallery or the PDF, so anything that depends on a repo fact is marked *confirm*.

### 1. Blocking findings

**1. Keyword search waits on the whole native chain.** L04 is the first packet that serves Field results, and it requires N06. L05, U09–U12, M02 and all of X therefore sit behind N01–N06 and their external inputs (licence, bundle, runtime linkage). The contract says keyword search works with inference off, and the plan says to prioritise keyword paths.
*Fix:* split L04 into L04a (keyword-only Field, typed availability, fake encoder port) and L04b (semantic integration). Move the encoder port and deterministic fakes from N04 to L03, which already uses synthetic vectors.

**2. The only optional scope is on the core path.** G02 requires D08 and U05 requires G02, so review cards wait on the email digest. U08 bundles the digest toggle with the invitation replacement, and X01, X03 and V04 require U08. There is no cut line.
*Fix:* drop D08 from G02. D08 requires G02 and exposes its own preference field. Move the toggle from U08 into a new U13 (← D08, U05). Cutting the digest then removes D08 and U13 and nothing else.

**3. Nobody owns "accept empty legacy input".** The binding section makes this conditional and assigns it to no packet. R02 (needs), R04 (offer types, commitment tags, closure attribution), R05 (phantom fields), U08 (invitation seeding) and U12 (forward reasons) all stop sending legacy values. The server removals X02 and X03 land after them.
*Fix:* add R00 (← A01) to make every legacy capability input optional and inert in GraphQL and MCP, with PG round trips. Close it as a no-op only with inventory evidence. R02, R04, R05, U08 and U12 require it.

**4. Browser acceptance has no runnable home.** U03, U05, U06, U10 and U12 claim browser checks "in the owning packet". Each lists one `client-files` widget test, and the only browser file is created by V02 at the far end. V02's own command is a widget test, which does not run its deliverable.
*Fix:* add U00 (← G01, U01) for the web-runner harness, locally seeded backend and disposable users. Each owning packet names its own `integration_test/statement_search/…` file and the unwrapped runner command. V02 composes the journey and lists the runner.

**5. Listed commands do not cover the stated evidence.**
- D02, L04 and V01 require serial MeritRank fixtures but list only `server-files`. No packet names an MR command.
- L03 requires a PG example, but its file has no `_pg` name.
- A01, I01, I02 and V04 are repo-files checks run under `server-files`. *Confirm* that profile selects those tags. If a filter excludes everything, the run is green with zero tests, and the "missing file is not red" rule does not cover that.
- X05 asserts "generated client compiles" from a server test.
- V03 (p95 on a reference host) and V05 (old-client upgrade screen, rollback) cannot be one PG test file.

*Fix:* every packet lists every command its acceptance needs, the handoff records executed-test counts, and zero executed tests is a failure.

**6. Native tests have no CI until I03.** N02–N04 and N06 invoke the crate and a mounted model from a Dart test. The "toolchain profile" is unnamed, and CI invocation lands last. Until then a worker without Rust or the bundle either blocks or skips. Linkage against the real runtime base is first proven in I01, after N02–N04 are built.
*Fix:* split I01 into I01a (cargo job, change detection, linkage probe in the real runtime base; ← N02) and I01b (image staging; ← I01a, N04). A01 names the bundle-path variable and a three-state result: pass, fail, or external gate unavailable. "Unavailable" must not close N01, N02 or I03.

**7. The plan adds two oracles.** D03 introduces a decline cooldown and hidden-pending expiry; neither is in the contract. A cooldown error on resubmit tells the author a decline happened, so the card was delivered, so the subject can see them. Expiry applied only to hidden items leaks the same thing through timing.
*Fix:* A01 defines the author-observable state machine. Cooldown and expiry apply uniformly and return the same receipt. D04 and D05 compare visible, hidden, blocked and unknown targets for identical responses.

**8. MCP approval is left to the implementer.** M01 says "prevent unattended approvals" and "explicit confirmation" with no mechanism. This is the consent boundary.
*Fix:* decide in A01. Either approval and publication are excluded from MCP with a documented reason, or they need a confirmation minted in the first-party client. M01 tests the chosen rule.

**9. The version floor is circular.** V05 sets `kDefaultMinClientVersion`, but no child may change the client version and the bump happens at push time, after V05. Proving the upgrade screen with a real old client needs a baseline build, which a PG test cannot produce.
*Fix:* V05 rehearses with a parameterised floor and the operator sets the real value at release. A01 freezes the baseline client's startup operation documents. X05 and V05 replay them against the final schema to show the gate still answers.

**10. Validation arrives too late to act on.**
- V01 is the first multi-account privacy proof and follows M02, U06, U10 and U12. It also has an open licence to "add missing guards". The contract's vertical-slice step has no packet.
- V03 is the first relevance and footprint measurement, with no tuning packet behind it.
- D02 evaluates subject-sees-author under each subject's identity. If the existing predicate is per-ego (*confirm*), a full-set search fans out per subject. "Show bounded query count" states no bound.

*Fix:*
- V01a (← D06, G01) builds the A/B/C/D harness that L04, M01 and M02 reuse.
- V01b is the final run, with fixes routed to owning packets.
- V03a (← N02, L03) measures footprint and offline ranking as a go/no-go before N03–N06.
- D02 states its budget at the A01 pilot cap.

**11. A01 is overloaded and partly circular.** It "decides" caps, cooldowns and owners that must exist before activation; an agent cannot sign those off. It freezes every operation, ID, error and Activity kind before implementation, with no amendment rule. The plan's baseline is `7e7ba560c`, while the contract and every UI source anchor are at `9baf17dbc`.
*Fix:* add H00, a human gate holding the named inputs, and have A01 fail if they are absent. A01 re-verifies every anchor at the implementation baseline. Fixtures change only through a reviewed diff, and G01, G02 and L04 validate them against real responses.

### 2. Dependency edits

| Key | Change |
|---|---|
| L01 | Split: L01a tokenizer and dictionaries ← A01; L01b statement index ← D05, L01a |
| L02 | ← L01a (was L01) |
| L03 | ← L01b; owns the encoder port and fakes |
| L04 | Split: L04a ← L02, L03; L04b ← L04a, N06 |
| L05, U09 | ← L04a in place of L04 |
| N05 | ← L02, D05, N01; drop N04 (the packet is PG-only) |
| N06 | ← N05, N04 |
| I01 | Split: I01a ← N02; I01b ← I01a, N04 |
| I03 | Add ← L04b (its AOT smoke returns keyword results after a timeout) |
| G02 | Drop D08 |
| D08 | ← D06, G02 |
| U13 | New ← D08, U05; X01 and V04 require it only if kept |
| R00 | New ← A01; required by R02, R04, R05, U08, U12 |
| R01 | ← A01; the D01 edge only serialises migrations, which the landing rule already does |
| U12 | Add ← R03 (both remove Watching and compact-card strips) |
| V01 | Split: V01a ← D06, G01; V01b ← V01a, M02, U06, U10, U12, L04b |
| V03 | Split: V03a ← N02, L03; V03b ← V03a, L05, L04b, I03 |
| V02 | Add ← X05 so the journey runs on the final schema |
| V04 | Add ← I02 (it documents bundle operations) |

By my count the longest chain drops from 20 to 18 and native work leaves it. The tracker grows from 56 to 66 beads: six splits plus H00, R00, U00 and U13.

### 3. Size, class and overlap

- **Overlarge.** D06 covers projection, counts, push queue, deep links, read sync, realtime and three reconcile triggers; split it at the response item. N05 covers statements, Requests, Posts, backfill and generation swap; split content from statements if the audit shows two owners. X01 is a nine-way join with an unbounded "replace legacy assertions"; bound it to the A01 inventory.
- **Misclassed by the plan's own rule.** DB or stateful work is complex. That covers D08 (send watermark), U04 (redirects, cross-device invalidation) and U10 (focus and scroll restoration across three layouts).
- **Double ownership.** Watching strips are in R03 and U12. Forward-reason chips are in R04 and U12. Map markers are in R03 and U10 with only "coordinate". The second packet to land cannot show a failing-before test. Assign Watching to R03, timeline chips to R04, incoming cards to U12 and markers to U10.
- **Shared files outside the serialised list.** Per the UI inventory, `inbox_card_actions` is touched by R04, U05 and U06, and `attention_mini_card` by U05 and U12. `profile_view_body` is touched by U01–U03, and `help_tag_visibility_notice` by R04 and U12. Add them to the serialised set.
- **Unowned transport.** L05 has only PG tests, and no packet adds the GraphQL operation U11 consumes. Put it in L05 with a real round trip.
- **Unowned scoring design.** The contract scores the full eligible set without an extension. No packet says where vectors are stored or where the dot product runs. Decide in A01, store in N05, and test the budget at the cap in L04b.
- **Inconsistent removal.** X02 keeps inputs inert until X05. X03 rejects them while MCP tools still advertise them until X04. Make X03 ignore-and-drop.

### 4. Privacy and release holes

- **Derived tables.** Only D01 tests that direct roles cannot read. L01, L02 and N05 add tables too, and D06 and D07 may. Give D01 a shared assertion and have the A01 check fail on any grant to a lane table.
- **Rollback generation.** The retained previous index still holds vectors for statements withdrawn since. N05's purge must cover every generation.
- **Native crash output.** N06 injects aborts. Require no core dump and no fixture text in the child's stderr. Its interactive crash guard needs a keyed, short-lived fingerprint, because query text may not be persisted.
- **Erasure and export.** D01 covers account removal only. Add author-side and subject-side erasure, return notes, and report copies that outlive the statement. X03 implies an export path exists, and nothing adds the new records to it.
- **Phantoms and self.** No acceptance line tests that unclaimed contacts cannot be targets (D04) or that the seeker is excluded as subject but not as author (D02, L04).
- **Background set.** The contract requires a reviewed NL/EN/RU background set separate from evaluation queries. The pre-A01 inputs omit it. Add it to H00 with provenance.
- **Model distribution.** Approval is a release gate, after the native lane is built. Move it to H00.
- **Pilot.** The contract wants consented real questions before cutover, but nothing deploys before cutover and there are zero statements. State that the pilot is offline on a purpose-collected corpus, and say where that corpus lives and when it is deleted.
- **Forward queries.** L05 derives the query from a Request's title and description. Searchexp validates single-skill queries only and lists multi-skill as open. Add a derivation and truncation rule to L05 and a Request-derived query class to V03.
- **Refresh.** "Refresh from MCP work" has no owner, and new migrations on main will collide with unreleased lane numbers. Add a refresh step before V05 that renumbers unreleased migrations and re-runs the A01 inventory.
- **Maintenance window.** No packet times the lexical backfill or X07 at operator-supplied production row counts.
- **Deploy safety.** I02 and V05 execute `deploy.sh` logic in tests. Require a sentinel that refuses any target outside a temp root.
- **CI.** *Confirm* the pipeline runs on the integration branch with deploy steps skipped, and say where CI fetches the licensed bundle. Otherwise I03's enabled gate is permanently "unavailable".
- **Layout matrix.** V02 tests 375, 660 and desktop. The UI contract says about 600 and 840, plus reduced motion and 48 dp targets, which no packet mentions.

### 5. Handoff

The recipes are no-context, so the bead body is the whole brief. Each bead needs:

- contract section and panel anchors;
- every command;
- a named regression profile in place of "neighboring";
- the serialised files it touches.

Rename the mechanically truncated test files, such as `d02_centralize_viewer_and_pg_test.dart`. Allow a directory per packet where one file would hold ten serial PG scenarios (D06, L04, V01).

### 6. Priorities

- **P0:** H00, A01, D01, D02, N01, L01a, R00
- **P1:** D03–D06, G01, G02, L01b, L02, L03, L04a, L05, N02–N06, I01a, U00, U01, U03, U05, U06, U09, V01a, V03a
- **P2:** D07, L04b, M01, M02, U02, U04, U07, U08, U10–U12, R01–R04, I01b, I02, I03, X01–X07, V01b, V02, V03b, V05
- **P3:** D08, U13, R05, V04

### 7. Coverage ledger

| Keys | Verdict | Required change |
|---|---|---|
| A01 | Amend | H00 gate; re-anchor at baseline; author state machine, MCP approval rule, bundle variable, scoring location; fixture amendment rule |
| D01 | Amend | Erasure and export for both parties; shared no-grant assertion |
| D02 | Amend | MR command; pinned context for the subject check; seeker-as-subject exclusion; stated budget |
| D03 | Amend | Policy and counters only; uniform cooldown and expiry |
| D04 | Amend | Limits at submit; phantom targets; identical responses across target states |
| D05 | Amend | Cooldown enforcement; report-copy retention; *confirm* moderation destination |
| D06 | Split | At the response item; no realtime event for hidden submissions |
| D07 | Keep | Undo window comes from A01 |
| D08 | Reclass C, re-edge | ← D06, G02; owns preference field; cuttable |
| G01 | Amend | Validate A01 fixtures against real responses |
| G02 | Re-edge | Drop D08 |
| L01 | Split | L01a / L01b |
| L02 | Re-edge | ← L01a; no-grant test; backfill timing |
| L03 | Re-edge | ← L01b; encoder port and fakes; PG command |
| L04 | Split | L04a / L04b; typed empty reasons; MR command; budget at cap |
| L05 | Re-edge, amend | ← L04a; GraphQL operation; query derivation rule |
| N01 | Amend | Bundle variable; three-state result; background set |
| N02 | Amend | Linkage in real runtime base; feeds V03a |
| N03 | Keep | None |
| N04 | Amend | Fakes move to L03 |
| N05 | Re-edge | ← L02, D05, N01; purge all generations; no-grant test |
| N06 | Re-edge, amend | ← N05, N04; crash-output hygiene |
| M01 | Amend | Approval mechanism per A01 |
| M02 | Amend | Re-run in enabled mode after L04b |
| U01–U02 | Keep | U00 follows U01 |
| U03 | Amend | Browser file and command |
| U04 | Reclass C | None |
| U05–U06 | Amend | Browser file and command; serialised inbox files |
| U07 | Keep | None |
| U08 | Re-edge, amend | Add ← R00; digest toggle moves to U13 |
| U09 | Re-edge | ← L04a, U01 |
| U10 | Reclass C | Owns markers; browser command |
| U11 | Keep | Consumes L05's operation |
| U12 | Re-edge | Add ← R00, R03; incoming cards only; browser command |
| R01 | Re-edge | ← A01 |
| R02 | Re-edge | Add ← R00 |
| R03 | Amend | Owns Watching; drops markers |
| R04–R05 | Re-edge | Add ← R00; R04 owns timeline chips |
| I01 | Split | I01a / I01b |
| I02 | Amend | Temp-root sentinel |
| I03 | Re-edge | Add ← L04b; CI bundle source |
| X01 | Amend | Bound to inventory; ← U13 if kept |
| X02 | Keep | None |
| X03 | Amend | Ignore-and-drop until X05 |
| X04 | Keep | None |
| X05 | Amend | Client command; replay frozen startup documents |
| X06 | Keep | None |
| X07 | Amend | Time the upgrade at operator row counts |
| V01 | Split | V01a early harness / V01b final run |
| V02 | Re-edge, amend | Add ← X05; runner command; 600 and 840, reduced motion, 48 dp |
| V03 | Split | V03a go/no-go / V03b release evidence; Request-derived class |
| V04 | Re-edge | Add ← I02, and U13 if kept |
| V05 | Amend | Parameterised floor; refresh step; re-run V01b and V02 |
| H00, R00, U00, U13 | New | As defined in sections 1 and 2 |

## Pass 2

**Verdict: close, but not ready to enter.** The arithmetic holds (65 children, 135 edges, 58 complex / 7 medium, depth 18) and panels 01–50 all have owners. Nothing was executed, and repo facts remain unconfirmed.

### First-review blockers

- **Resolved:** 1 (keyword path off native), 2 (digest cut line), 3 (R00), 5 (commands), 7 (oracles), 8 (MCP approval excluded).
- **Partly resolved:** 4 (U10 and U11 gaps), 6 (I00 has no linkage command), 9 (old-client bundle unowned), 10 (V06 is not a gate).
- **Declined:** 11 (H00). Acceptable, but the build-time inputs it would have held now have no holder.

### Residual issues

1. **Regression: the native lane waits on consent.** V06 ← L03 ← L01 ← D05 and N03 ← V06, so N03–N06 and I01–I03 cannot start before D05. Make L03 ← L00 only, since it is pure. Move its keyword-only PG example to L04 and add L04 ← L01.

2. **Toolchain focus commands.** N02, N03, N04, I00 and V06 run `server-files` on files that must be `toolchain`-tagged and "outside ordinary selection". That either selects zero tests or runs without the toolchain. State the selection rule, and have A01 prove each tag claim with a canary file.

3. **Bead body is undefined for no-context recipes.** Packets carry no contract anchors and depend on the Binding and Test-command sections. Add one rule: body = packet + both sections verbatim + contract § references (for example D06 → §1 "Visibility is a live delivery condition").

4. **Unheld build inputs.** Rust toolchain, `TENTURA_ENCODER_DIR` mount, Docker, browser stack, V05's old-client bundle, and row counts for X07 and L02.
   - Add them to the activation checklist.
   - A01 archives the baseline web build by digest and records proposed row counts.
   - State that I03 closes on the local bundle and that licensed distribution is release-only.

5. **I00.** Host `cargo test` does not prove a load on the runtime base. Add `scripts/statement_search/native_linkage.sh`.

6. **V06.** "Record provisional results" cannot block N03. Make it fail against A01's memory and latency thresholds.

7. **Digest cut line leaks.**
   - M01 lists "preferences", which D08 owns, with no edge. Drop it.
   - V01 asserts "pending digest" without D08. Move it to D08 as a hidden → visible → hidden check at send time.
   - V04 precedes U13. Have D08 and U13 own their own guide and privacy lines.

8. **Acceptance in the wrong packet.**
   - D03: "valid unlinked submission" and "repeated retries" need D04's submit. Move them to D04.
   - V01: "Recheck through browser journeys V02" is downstream. Move it to V02.
   - U11: the hover and focus claim has no browser file and no U00 edge. Move it into U12's browser file.
   - U10: medium, wide and 600/840 checks have only a 375 command. Add 660 and 1280 commands, or state in-test resize.
   - M01: delete "explicit confirmation… Prevent unattended approvals"; the exclusion supersedes it.

9. **Contract gaps.**
   - Requests and Posts need uncentered similarity, validated separately. L03 is centered only, N05 stores a mean for all types, and V03 has no content class. L03 should name per-type scorers and V03 should add a Request/Post class.
   - §6 requires the hidden-author scenario in keyword-only, semantic-only and combined modes for Field and Forward. No packet runs semantic-only end to end. Add the matrix to L06 and V01.

10. **Ownership and class.**
    - Deleting `help_tag_visibility_notice` is unassigned: R04 preserves it and U12 is unordered against R04. Name it in X01.
    - R01 retests tag-free create without an R00 edge. Delete that sentence.
    - R05 (local-storage purge) and U07 (cross-device snooze and Undo) are stateful, so complex by the plan's own rule.

11. **Minor.** "One longest chain" is wrong: D05 → D06 → V00 → L04 ties at 18.

### New packets

- **Sound as written:** R00, D09, V00, L00, L06, U00, U13.
- **Need the fixes above:** I00 (5), V06 (1, 6).
- **Still the largest packet:** A01 holds the inventory, all fixtures, policy defaults and startup documents. If it stalls, split at the executable inventory check.
