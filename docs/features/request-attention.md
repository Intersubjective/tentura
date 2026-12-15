# Request attention — obligations, updates and the clearing ritual

**User-facing:** what appears on **My desk** and **For you**, why a Request is on one of them and not the other,
what the dot and the number mean, and how a person brings a surface back to zero.

**Status.** This is the durable product contract for Request attention. It governs new work and reviews.
Parts of it are already implemented, parts are not; the implementation state and the route from here are tracked
in [`docs/plans/request-centric-attention-plan.md`](../plans/request-centric-attention-plan.md) (revision 3).
Where this document and any plan disagree, this document states the intent and the plan states the schedule.
Where this document and the code disagree, the code is a defect or the feature is unshipped — check the plan
before assuming either.

Terminology: user-facing **Request** is internal `Beacon`; **My desk** is `my_work`; **For you** / Activity is
`inbox`. See [`CONTEXT.md`](../../CONTEXT.md) § My desk.

---

## 1. One Request, one primary surface

A Request is on exactly one primary surface for a given viewer, derived from that viewer's relationship to it:

```
responsible(viewer, request) =
      authored, any status except draft (archived included)
   OR holds an active help offer
   OR holds at least one authorized live obligation

primary surface = responsible ? My desk : For you
```

The surface is **derived when read, never stored**. Offering help moves a Request from For you to My desk;
withdrawing moves it back. On overlap, My desk wins.

**Invariant:** live events about a Request appear under that Request, on its primary surface, and nowhere else.
There is exactly one deliberate exception, §7.

_Avoid:_ storing a surface on a receipt; deciding placement from the event's type or its deep-link target instead
of from responsibility; showing the same live Request on both tabs.

## 2. Two classes of event

| | **Obligation** | **Optional update** |
|---|---|---|
| Meaning | somebody is waiting on this person | something happened they may want to know |
| Indicator | **number** | **dot** |
| Control | a **CTA** that captures a decision | a **×** that clears it |
| Leaves when | the underlying domain transition happens | the person clears it, or opens the Request |
| Lives on | My desk only | either surface |

Obligations can only exist on My desk: holding one is itself a reason the Request is on My desk. For you
therefore never shows a number.

A pinned unanswered forward is an **invitation**, not an obligation — it waits for a decision but nobody is owed
work. It is not counted, and it is not swept (§7).

_Avoid:_ promoting "important" or mandatory-delivery notifications into obligations; classifying by event type
alone — the same event is an obligation for one recipient and an optional update for another (a help offer
obliges the author, informs everybody else).

## 3. Three independent states

```
read:       unseen   → seen                       reading, in History or in a discussion
cleared:    uncleared → cleared                   an explicit × , or opening the Request
settled:    live     → resolved | superseded | expired    a domain transition
```

These never substitute for one another:

- reading something never clears it and never settles it;
- clearing never settles — a swept surface does not mean work was done;
- settling removes an obligation even if its receipt was never read;
- marking a cleared optional item unread is an explicit un-clear (#601): that one item is active
  again and back under Unread; it never revives an obligation or anything the person did not name.

A pending-decision Activity stream row shows “waiting for your answer” and a chevron, but no ×.
Opening the row starts review; it does not settle the obligation.

_Avoid:_ using "seen" as the storage for "cleared"; inferring settlement from a row disappearing from a surface.

## 4. Clearing

**Gestures.**

| Control | Clears |
|---|---|
| × on an event | that one optional event |
| × on a Request card | that card's optional events and its outcome notice; obligations and the Request remain |
| Opening the Request | the optional events captured at the moment it opened |
| **Dismiss all** (For you) | every row on the surface that carries its own × |

**Boundaries.**

- Clearing is always the result of a deliberate gesture. Scrolling, rebuilding, switching tabs, background
  refreshes and previews clear nothing.
- Opening a Request clears a **snapshot** taken when it opened, after it successfully displays — so an event that
  arrives while the person is reading survives, and a failed or forbidden navigation clears nothing.
- Opening a child Request clears the child only.
- Opening a review deep link clears that Request's optional updates and leaves the review obligation live.
- Reaching the bottom of a discussion marks its messages **read**; under §3 that is not clearing.
- **Dismiss all never applies a decision on the person's behalf.** It skips unanswered forwards, pending prompts
  and anything else awaiting a choice, and it never touches obligations.
- Clearing a card never archives the Request, never withdraws help, never leaves Watching and never touches
  review data.
- An explicit dismissal can be undone for a short window; undo never reverses somebody else's action, and never
  reverses accepting help, submitting a review, or an expiry.

**What "cleared" looks like.** Because Dismiss all leaves decisions alone, a cleared For you can still show its
pinned zone. Three states must read differently: *nothing here*, *nothing new* (cleared — the decision zone may
still be there), and *nothing matching this filter*.

The cleared state is **rewarded**: a light illustration, "You're caught up", and — after an explicit sweep —
the number that sweep actually cleared. The reward belongs to the cleared voice only, and it is withdrawn
whenever the celebration would be untrue: a sweep that did not finish, one with members the server could not
clear, a sweep that was undone, a loading or failed surface. If a pinned decision remains, the
cleared stream says "No new updates" rather than "You’re caught up".

My Desk carries the same idea as one quiet line above work that is still listed — *nothing is waiting on a
response* — and never over an empty desk, where "caught up" would be a reward for having nothing.

_Avoid:_ a sweep that silently rejects forwards or skips prompts; celebrating "all clear" while decisions are
pending, while loading, offline, or after a partial sweep; clearing that only covers the rows currently loaded on
screen.

## 5. Obligations

Every obligation kind ships with:

1. a **CTA that captures a decision** — a sheet or popup asking for a choice or an input;
2. the **domain transitions** that resolve it;
3. a **decline path**, where the domain allows one, that is truthful to the person waiting.

**There is no bare "Done".** Nothing in the product can be honestly resolved by acknowledgment: responding to a
help offer requires a response, submitting a review requires a package. A proposed obligation that would need a
bare Done button is an optional update wearing the wrong clothes.

Opening a CTA, cancelling the sheet, failing to navigate, or saving an unsent draft resolves nothing.

**Review obligations are not declinable.** Reviews end by sending the package, by the window closing, or by the
author cancelling. This is a standing domain rule, not an oversight.

**Nothing disappears unexplained.** When an obligation ends by expiry or cancellation rather than by the person's
action, it is replaced by an optional update saying so, which the person then clears. A number that falls on its
own with no explanation destroys trust in the number.

_Avoid:_ an obligation with no exit at all — it pins the badge forever and turns the count into wallpaper;
dismissing an obligation privately, which lies to whoever is waiting.

## 6. Order and indicators

**Order.**

- A new obligation promotes its Request to the top of **Needs you**.
- An optional update changes a dot, a preview and an event list — never a position.
- A Request entering a surface establishes its place then; it keeps it.
- Explicit actions may move things between zones (rejecting a forward unpins it; restoring repins it). That is a
  state change, not a bump.

**Indicators.**

```
request.dot   = has at least one uncleared optional event or uncleared outcome
request.count = number of live obligations on it

my desk.dot   = any owned Request has a dot          my desk.count = sum of request.count
for you.dot   = any dismissible attention, pending forward or pending prompt
for you.count = never
```

Dot and number are independent: a Request with both shows both, and a tab shows its dot whether or not it also
shows a number. Indicators do not hide because the tab is currently open.

The For you section header counts visible pinned entries; a collapsed setup row counts once.
While more offers are available, the section header keeps the server aggregate.

**One predicate.** The rule deciding what a list shows by default and the rule behind its indicator are the same
rule, implemented once. A tab that lights up and then shows nothing to act on is the failure this prevents:
whatever is counted must be reachable — including archived Requests, whose attention lights the tab only if the
Archive filter actually exposes it.

**Card unread count (#525).** A card's unread count skips system lines, exactly as its preview does, so the number
never counts a line the card cannot show.

**Rail tap (#525).** Tapping **My desk** while already on it scrolls to the first Request that needs attention.

_Avoid:_ reusing event totals, forward-sender counts or page lengths as a badge; counting Request cards where the
contract counts obligations.

## 7. Forwards, outcomes and prompts

- An **unanswered forward** stays pinned at the top of For you regardless of age, until the person decides.
- Once answered — help offered, forwarded on, watched, rejected — it leaves the pinned zone and remains as a
  dated **outcome row** in the stream.
- **Outcome rows are dismissible** (×). They never bump, never group, carry no sub-cards and no dot. They are a
  trace of the person's own past action, not a second attention object.
- A "You're helping" outcome is the one deliberate exception to §1: the Request's live attention is on My desk
  while a dated trace of the decision stays in For you. Removing that trace entirely is a possible future
  simplification; until then it must always be dismissible, or the surface can never reach zero.
- Rejecting keeps a **Not interested · Restore** row; restoring re-pins the forward.
- Watching is a **collection of stances**, reachable from For you's overflow menu. Clearing a watched Request's
  updates never stops watching, and the collection never depends on unread events to stay reachable.

_Avoid:_ a residue of undismissable rows — a surface that cannot reach zero has no ritual, and the dot stops
meaning anything.

## 8. Child Requests and reviews

- A **child Request is its own attention object**. Creating one leaves a single optional notice on its direct
  parent; everything that happens inside the child belongs to the child.
- Hierarchy notices propagated to ancestors are **timeline-only**: they appear in the Request's log without a
  dot, a count or an effect on order.
- **Review events follow the ordinary rules**: actionable review work is an obligation on the Request;
  informational review updates are optional updates on that same Request. Reviews are never a separate inbox.

_Avoid:_ child activity bumping or lighting up the parent; a review living anywhere other than on its Request.

## 8a. How the surfaces speak

Three rules govern copy on these surfaces. They are easy to "fix" back, so they are stated here rather than left
in a plan.

**Object headlines on For You, event headlines in History.** On For You the Request is the subject — the card is
headed by what is being asked, and the events sit under it. Notification History is a chronological receipt log,
so it keeps event headlines ("X offered help"). The same receipt legitimately reads differently on the two
surfaces; this is not a duplication to be unified.

**A tombstone speaks in the past tense.** An outcome row is a memory of an act, so it needs a subject, a verb and
a tense: *"Вы предложили помощь"*, not *"Вы помогаете"*; *"Вы начали следить"*, not *"Вы наблюдаете"*;
*"Автор закрыл запрос до вашего ответа"*, not *"Закрыт до вашего ответа"*. A bare state label reads as a
mysterious status rather than as something the viewer or somebody else did.

**Register.** Labels about me are first person or bare participle chips — «Помогаю», «Слежу» / "Helping",
"Following". System sentences addressed to me stay second person — «Вы предложили помощь». Never «Вы помогаете»
as a chip.

_Avoid:_ carrying a state only in a chip that a screen reader reads out of context; naming a destination the app
does not actually use (a "return to Needs me" action whose tab is called something else).

## 9. History, timeline and what survives clearing

- **Notification history** is the separate, complete, chronological receipt log across both surfaces, with search.
  It is not a primary surface, and its read/unread controls stay inside it.
- The **Request's timeline** shows what happened on that Request, including the viewer's own authorized receipt
  history. Personal receipts are never published into shared room activity.
- **Clearing is not deletion.** Cleared and resolved records are retained; retention never removes a live
  obligation or an uncleared update.
- Every event type must declare **where its content survives** after clearing. A type whose content exists
  nowhere else either cannot have clearing as its only exit, or is exempt from retention deletion.
- Honest limitation: events lost before this model existed — overwritten by collapse or removed by the old
  retention rule — are not reconstructed.

_Avoid:_ promising "it's always in the log" without checking that the type actually has a durable home.

## 9a. Reset counters

Settings carries one repair: **Reset counters**. It is a *recheck*, not an erasure — it re-derives the
viewer's obligations and updates from their source state, settles what is obsolete, creates what is missing,
and recomputes the summaries. Optional clear state, Inbox stance, source actions and History all survive it.

- A correct run may still leave dots and counts on the surfaces. That is the account's real work, so the
  result is reported as **"Counters refreshed"** and never as "all caught up".
- A repair that failed says so. Nothing reports success it did not have.
- A run may come back with outstanding actions it **cannot** repair from their source. Those are reported
  plainly, beside the refreshed result rather than instead of it: they stay on the list as they are, there is
  nothing on that screen that fixes them, and running the command again later is safe. No action is offered,
  because none would do anything.
- One run at a time, with progress while it runs.
- It repairs the **invoking client**. Sessions on other devices are not invalidated and keep their own cached
  indicators until they next refresh — see the plan journal's U17c entry for the open contract item.

_Avoid:_ naming this in the user's view with the words the implementation uses for it, or letting "Reset"
read as a promise to delete something.

## 10. What every new event type must declare

Before a new event type ships, it declares — per recipient role, not per type:

| | |
|---|---|
| scope | Request-scoped or account-scoped |
| recipient predicate | the exact role/reason condition for this variant |
| class | obligation or optional update |
| placement | primary attention or timeline-only |
| group key | the Request, for every Request-scoped event |
| action | for obligations: the decision-capturing CTA and its target |
| logical task key | for obligations: stable identity plus lifecycle generation |
| resolution | the domain transitions that settle it |
| clear policy | for optional updates: explicit × and/or open; obligations may not declare one |
| ordering effect | new obligations promote; optional updates never do |
| recoverable via | where the content survives clearing |
| tests | executable producer and transition coverage |

This is machine-enforced: [`docs/contracts/updates-event-contract.json`](../contracts/updates-event-contract.json)
plus the architecture tests in `packages/server/test/architecture/` and `packages/client/test/architecture/`.
Enum coverage is exhaustive — a runtime event type with no declaration fails the build, and there is no implicit
"optional by default" fallback.

## 10a. Notification copy

Push, immediate email and digest text is written by one place only: the server `NotificationCopyRenderer`
(`packages/server/lib/domain/notification/notification_copy_renderer.dart`). Producers store structured facts in
`presentation_payload`, never channel text; the channel layer renders at delivery, per recipient, in their locale.
The full per-key sentences (EN and RU) are in [`notification-identity-spec.md`](../plans/notification-identity-spec.md) §5.2.

Rules:

- **Who, what, which.** Every line names the entity (Request title or Post label), the actor (live display name) and one
  verb phrase. A part is dropped only when it does not exist or the recipient may not see it.
- **Entity first.** The entity label takes the most prominent slot: push title, start of the email subject, digest group heading.
- **Render at delivery.** Text is never translated from stored English; stored `title`/`body` are an in-app legacy fallback only.
- **Never show what the recipient cannot read now.** The label needs read access at render time and the actor name needs
  no block between the pair; otherwise the generic fallback applies. A blocked pair is not sent at all.
- **Russian without guessing.** Names stay in the nominative, never declined; prefer present tense or noun forms, use the
  «(а)» convention when a past-tense verb is unavoidable, and real one/few/many plurals.
- **Safe text.** Interpolated strings are normalized and truncated by graphemes; push text is plain text, email HTML is escaped.
- **Vocabulary.** Only the words in `terminology.mdc`; `scripts/check-user-facing-terminology.sh` stays green.

Limits (graphemes): push title 50, push body 140, email subject 78, digest group heading 80, digest event line 160,
excerpt 80, Post root text in a label 40.

Every `presentation_key` has a row in the renderer. The keys are:

- `relay_received`
- `help_offer_submitted`
- `help_withdrawn`
- `forward_declined`
- `offer_accepted`
- `offer_declined`
- `offer_removed`
- `commitment_released`
- `room_message_posted`
- `post_first_response`
- `post_expiring_soon`
- `request_status_changed`
- `beacon_hierarchy_status_changed`
- `deadline_changed`
- `deadline_reminder`
- `coordination_changed`
- `baton_asked`
- `baton_taken`
- `baton_all_answered`
- `author_invite_received`
- `author_invite_accepted`
- `author_invite_declined`
- `plan_step_due`
- `plan_step_turn`
- `plan_change_pending`
- `plan_step_reminder`
- `plan_step_overdue`
- `plan_step_late`
- `plan_cant_make`
- `plan_step_unassigned`
- `plan_edited`
- `plan_step_done`
- `forward_helped`
- `closure_opened`
- `closure_opened_bookmark_only`
- `closure_draft_reminder`
- `closure_finalized`
- `closure_cancelled`
- `request_stale`
- `mutual_connection_formed`
- `invite_accepted`

## 11. Change control

- Product intent lives here. Schedules, unit breakdowns and migration mechanics live in
  [`request-centric-attention-plan.md`](../plans/request-centric-attention-plan.md).
- This document supersedes the allocation and indicator rules in
  [`new-stuff-indicators.md`](new-stuff-indicators.md) (written for the retired client-side marker mechanism) and
  refines decisions D1–D13 of
  [`work-activity-redesign-plan.md`](../plans/work-activity-redesign-plan.md), which remains the record of the
  shipped responsibility split.
- Changing any rule here is a product decision: record it here first, then in the plan, then in code.
