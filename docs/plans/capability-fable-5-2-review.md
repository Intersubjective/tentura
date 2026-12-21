> Independent review by Claude Fable 5.2, high effort, 2026-12-21. The response below is verbatim. See the [plan](capability-statement-search.md), [inventory](capability-ui.md) and [mockups](capability-ui.pdf).
>
> Maintainer note from Codex — Recommendations remain open. Tentura prohibits golden tests. Use structural Flutter tests and browser checks for the layout matrix in item 12. Verify visibility semantics against Tentura before changing policy.

# Review: attributed statements and unified Field search (Tentura)

**Verdict.** The approval and visibility model is sound and matches the owner requirements. The plan is not ready to build as sequenced: five problems can break discovery or the server.

**Read.** All three Markdown files and all 39 PDF pages. **Unread (not supplied):** `capability-ui.html`, `capability-ui-critique.md`, ADRs 0001/0012, the searchexp reports and scripts, `capsearch/embed.py`, all client and server sources, CI and deploy scripts, privacy copy and the design system. Repo claims in the plan are unverified. The mockups are static and schematic, so they prove nothing about Flutter behaviour.

## Blockers

### 1. Turning inference off removes all capability discovery (§3.3, §4; screens 06, 29)
- **Failure:** With `SEMANTIC_SEARCH_ENABLED=false`, or the encoder down, literal search covers only names, handles, Request titles and Post roots. Tags are gone, so "PostgreSQL" finds no person and Forward suggests nobody.
- **Mitigated:** name and title fallback, manual Forward.
- **Change:** add literal matching on approved statement text behind the same three checks, as a fallback and a hybrid signal.
- **Accept:** with the flag off, "PostgreSQL" returns Alex with Maria's attributed sentence, and the §6 hidden-author scenario passes on this path.

### 2. Every visible person with a statement is presented as a match (§2 scoring; searchexp; 01, 07, 29, 30)
- **Failure:** "plumber" returns Alex with a PostgreSQL quote under "Suggested for this Request" and "Matches your search". searchexp says 86–88% of failures had no visible match and that a global cutoff failed. §4 and 07 promise weak-match handling, but §2 forbids a threshold.
- **Failure:** 29 shows a rewritten query ("Move a PostgreSQL database") that an embedding model cannot produce. It also shows Alex already ticked; confirm that is the user's selection.
- **Change:** label semantic results "Closest statements", cap them at five and never preselect. Derive the Forward query deterministically from title and description. Define "weak" with a relative rule tested in the pilot.
- **Accept:** a nonsense query shows no "match" wording and at most five people; nobody is ticked without a tap; the pilot has no pagination.

### 3. One bad input can crash-loop the whole server (§3.2, §3 "retry safely", §5)
- **Failure:** a statement triggers a native abort in the runtime, which panic containment does not catch. The process restarts, the durable queue retries the same revision, and login, Requests and Forward go down too.
- **Mitigated:** flag, degraded health, bounded inputs; the plan admits the crash risk.
- **Change (no new service):** record the in-flight revision before each FFI call and quarantine it after one crash. Start with semantics disabled after two crashes in ten minutes. Keep liveness independent of semantic readiness.
- **Accept:** after an injected SIGSEGV during embedding, the server recovers, literal search works, the revision is marked failed and there is no third crash.

### 4. Destructive single-window cutover into an empty system (§5, §6)
- **Failure:** day one has zero statements, legacy routing is deleted, and quality on real Russian and English questions is measured only after release. After reopening, the only recovery is "repair forward".
- **Change:** split into two releases.
  - **A:** delete private labels, stop legacy writes, hide legacy UI, and ship statements, approval and literal unified search.
  - **B:** enable semantic search and drop legacy tables after a gate.
- **Accept:** gate numbers are agreed before A (blinded top-three usefulness, p95 latency, memory). Rust-versus-reference parity is defined as a tolerance on the production CPU class. The previous client against the new server shows an upgrade screen and does not crash.

### 5. The visibility contract is ambiguous and may be unstable (§2; searchexp)
- **Failure:** the three-check table is one-way (viewer sees author and subject). The surface table uses `mutuallyVisiblePeerIds`, which also requires them to see the viewer. These give different results.
- **Failure:** "subject sees author" is evaluated "under the subject's identity" per statement and read, with no stated context or cost. searchexp found that repeated MeritRank draws change visibility substantially. If Tentura's visibility is not deterministic, statements flicker for everyone and §6's "exactly the same ordering" test cannot pass.
- **Change:** write one predicate per surface. If needed, store subject-sees-author eligibility with a staleness bound, with blocks applied immediately.
- **Accept:** the same query run 20 times on an unchanged graph returns identical results; a block takes effect on the next read.

## Major

### 6. Abuse limits are named but not defined (§1, §3.1; 10, 13, 15, 16)
- **Failures:**
  - A declined author edits and resubmits forever.
  - A newly connected member receives dozens of old hidden submissions at once.
  - Someone publishes 200 self-statements to win every query, because max-per-subject rewards breadth.
  - Report has no recipient or record, and the return note cannot be reported.
- **Mitigated:** cards only from visible authors, generic notifications, attribution.
- **Change:** set numeric caps per author–subject pair, per subject and per day. Add a cooldown after decline, expiry for undelivered submissions, a text limit equal to the encoder window, and a report record with an owner.
- **Accept:** each limit has a number and a test.

### 7. Consent copy understates the audience; some signals leak (§1, §2; 09, 14, 16, 19)
- 09, 16 and 19 say "profile, search and forwarding", but §2 also exposes statements through MCP. Say so, or keep statements out of MCP for the pilot.
- Global suspension tells any third viewer that the subject no longer sees the author. This follows from the owner rule; accept it explicitly.
- 14 shows only "Submitted". I recommend showing "Approved" to authors, with decline staying indistinguishable from pending.
- Submitting about an unknown, deleted or unclaimed ID must look identical to a valid submission.
- No screen shows how an author reaches a subject they cannot see.

### 8. The review sheet is fragile on small screens (16, 37)
- **Failure:** 37 already fills 375×667 at default text size. With the keyboard open or large text, the decisions leave the screen.
- **Failure:** one note field serves both decisions, so "Thanks!" can be sent with a mistaken Decline.
- **Change:** keep the note for either decision but collapse it behind "Add a note". Pin the actions, and relabel to "Decline and send note" when text exists.
- **Accept:** at 375×667, 200% text and keyboard open, the full statement and both actions are reachable.
- **Copy:** "Написала о вас" (37) and "her profile" (20) assume gender. Use neutral wording.

### 9. Feedback card and invitation nudge (§1; 15, 17, 18)
- **Failure:** the only button in 18 is a primary "Later", so leaving the picker snoozes the card for three days.
- **Failure:** 17 shows faces and 18 shows initials for the same people.
- **Failure:** three actions in one row will not fit Russian at 375.
- **Gap:** nothing covers three or more people, repeat snoozes, expiry or "one written, one left".
- **Gap:** 15 demotes the essential invitation prompt from a button to a chevron row. Keep a visible action.
- **Change:** keep faces, Later and Dismiss on the card and give the picker a plain Close. Use the same avatars in both, and have "+N" count visible people only.
- **Accept:** fake-clock tests cover snooze, expiry and partial completion.

### 10. Related Requests (§1; 10, 16, 19, 30)
- The label is plural, but §1 stores one ID.
- "Participant" is undefined for open Requests (forwarders, declined offers).
- The link row wraps and orphans "↗" in English; 37 fits only by shortening the title.
- **Change:** one server predicate, a singular label and a stacked, truncated row.

### 11. Removals that need a decision (02, 22, 24, 36, 38; §4, §5)
- 24, 02 and 36 show existing Requests losing their icon. Decide whether to copy the derived icon and colour into the new visual ID before dropping slugs.
- 38 drops "people will see by name that you forwarded it", but 27 still shows named forwards. Its note says to keep the disclosure; the mockup does not.
- The plan gives users no notice before private labels are deleted, and backups keep them until expiry.
- 02 adds "Map filters" and 22 adds "Location" without explanation. Confirm or remove them.

### 12. Accessibility and adaptive coverage (01, 05, 07, 08, 15, 23, 29, 36)
- Only one wide screen and one Russian screen exist. There is no medium width, dark mode or large text.
- 07 draws one of the four promised empty states.
- Attribution is small grey text inside nested tap targets.
- The review card uses error red for a neutral task.
- Icon and colour swatches need names.
- **Accept:** Flutter goldens at 375, 600, 840 and 1280 in English and Russian for 01, 09, 16, 17, 29 and 30. Attribution has a 48 dp target and is announced as "By Maria Silva about Alex Kim".

### 13. Deployment gaps (§5)
- **Mitigated:** digest-pinned bundles, atomic staging, layer inspection, offline reuse, rollback bundle.
- **Gaps:**
  - Where the 222 MiB bundle is hosted, and under which licence.
  - Native library compatibility with the base image (unverified).
  - Statements approved after a model upgrade are missing from the old index on rollback.
  - Every Forward open costs an inference with no stated deadline.
- **Accept:** semantic calls fall back to literal after a deadline; rollback reconciles missing revisions.

### 03 and 04
Both are suitably minimal. Add only two rules:
- System back equals "Back to results" after a search arrival (03).
- A located result hidden by active filters says so (02, 03).

## Recommended sequencing
1. Settle the decisions below, then write the visibility predicate and the limits.
2. Release A: statements, approval, Activity, both nudges and literal unified search including statement text; private labels deleted.
3. Seed the pilot, run the blinded evaluation, and pass crash and parity tests.
4. Release B: semantic people search, Forward suggestions and the legacy drop.
5. Later: semantic Requests and Posts, and the email digest (21).

## Owner decisions
1. Is "visible to viewer" one-way or mutual?
2. Is bounded staleness acceptable for the subject-sees-author check?
3. One window or two releases?
4. Go/no-go thresholds for quality, latency and memory.
5. Numeric abuse limits, and who handles reports.
6. Are statements in MCP during the pilot?
7. Do authors see "Approved"?
8. Do existing Requests keep their icons?
9. Is there a notice period before private labels are deleted?
10. Model hosting and licence sign-off.
