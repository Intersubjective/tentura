# Request (internally: Beacon) & Discussion — product spec (as shipped)

User-facing behavior of a **Request** (internally: **Beacon**) and its **discussion** workspace (internally: `beacon_room`). One conversation inside the discussion is a **thread** / **тема**; the built-in thread is **General** / **Общее** — the **only** public conversation on each request. For product direction and philosophy, see [`../Tentura_current_status_quo.md`](../Tentura_current_status_quo.md).

## What a Request is

A **Request (internally: Beacon)** is a **request for help** that can be forwarded person-to-person, committed to, coordinated, and closed. It is not a discussion thread or a feed post.

Each request has:

- a **need** (what is being asked for),
- **context** (where/when/constraints),
- optional **media**,
- a **lifecycle** (open → closed → optional review window → review complete),
- a **forward chain** visible to people on that path,
- and optional **child requests** linked through an immutable nesting parent (`parent_beacon_id`).

There are **no comments** on beacons. Updates happen through structured coordination in **General**, not open-ended replies on a public surface.

## Home surfaces

Bottom navigation (default tab: **My Work**):

| Tab | Role |
|-----|------|
| **My Work** | Requests I authored and/or offered help on |
| **Inbox** | Requests forwarded to me that need triage or passive follow |
| **Friends** | People in my network (forward targets, trust) |
| **Profile** | Account, capabilities, settings |

**Inbox** has two tabs:

- **Needs me** (user-facing label since U094: EN "Waiting on you", RU «Нужен ваш ответ») — actionable triage (forward, offer help, not for me, move to watching).
- **Watching** — I chose to follow without offering help.

**Not for me** is an **archive** (overflow menu), not a third inbox tab. Rejected items leave the active triage queue.

## Request detail

Opening a request shows a **coordination header** (shared situation + personal obligation) and three surface tabs below the app bar:

| Tab | What the user sees |
|-----|-------------------|
| **NOW** | Coordination header card (**NOW**, **YOU**, **Details**, **ACT**), pinned facts, and **child request** cards (published children plus the viewer's unpublished drafts) |
| **Chat** | **General** conversation when admitted (message list + composer); tab label is the short form of the discussion workspace — see [`.cursor/rules/terminology.mdc`](../../.cursor/rules/terminology.mdc) |
| **People** | Author, helpers, forwarders, discussion participants |

The **Activity log** (coordination timeline) is no longer a tab — it opens from the request overflow menu as a full-height adaptive sheet (`labelBeaconTabLog`).

The header rows (**NOW**, **YOU**, **Details** when schedule/location/definition exist, **ACT**) summarize phase and next action. Copy is shared for everyone in the same visibility tier; **YOU** and **ACT** are personal. Mini-avatars for involved people appear on the **General** card (not in the header).

### Lifecycle (user-visible)

While **open**, the author may signal whether more help is needed or enough help is in motion. Helpers can **offer help** openly (with a note); the author may respond per offer about **fit and coverage** — coordination metadata, not approval of a person.

When the author **closes** successfully, eligible participants enter a **review window** to acknowledge contributions privately (see [`../beacon-evaluation-principles.md`](../beacon-evaluation-principles.md)).

Closing or cancelling a parent does **not** auto-close children; admitted participants on related requests receive **hierarchy notices** in their own General threads (generic copy only — no private ancestor content leaked to child-only viewers).

## Discussion model

### General-only conversation

The **Chat** surface exposes one addressable conversation per request:

| Surface | Meaning |
|---------|---------|
| **General** | The main conversation (`thread_item_id` null in storage): messages, replies, mentions, polls, facts, plans |
| **Child requests** | Separate published beacons under this parent — cards on the parent, full detail via normal request routes |

Retired **ask**, **commitment (promise)**, and **blocker** coordination-item threads are no longer list rows or navigation targets. Server thread scope machinery remains for internal fixtures; the product path is General-only. The one live thread scope, Request **Questions**, sits outside the discussion and has its own audience: [`beacon_questions.md`](beacon_questions.md).

**Plan** and plan-step coordination items are not Discussion list rows; plan work surfaces in General and the Log.

### Dormant item-thread plumbing

Per-item discussion threads (non-null `thread_item_id` on `beacon_room_message`)
were retired with General-only Chat, but the **server and client wiring is kept
on purpose** — columns, GraphQL args, access helpers, and `DORMANT(item-threads)`
markers — so sub-discussions inside a request could return without a greenfield
schema. Production enforcement remains the DB General-only guards plus
`DiscussionScopeDisabledException`; the item-participant access path is
dormant under production policy.

The **live** reuse of that plumbing is Request **Questions** (lobby,
`coordination_item` kind 7): one scoped thread per request, separate from
General, with its own audience policy. See [`beacon_questions.md`](beacon_questions.md).

Full rationale, live vs dormant inventory, revival outline, and reviewer rules:
[`../adr/0013-item-thread-plumbing-kept-dormant.md`](../adr/0013-item-thread-plumbing-kept-dormant.md).

### Child requests (nesting)

A **child request** is a normal beacon with its own owner, membership, help offers, forwarding, review window, and trust attribution. Parentage is immutable and assigned only at creation.

| Capability | Parent admittee (no child admission) | Child admittee |
|------------|--------------------------------------|----------------|
| See child card on parent | ✅ (summary via linked-detail read) | ✅ |
| Open child General | ❌ | ✅ (independent admission required) |
| Inbox / My Work involvement for child | ❌ | Per normal involvement rules |
| Forward / offer help on child | ❌ | Per normal child policies |

Parent admission does **not** grant child discussion access. A forward to the child creates ordinary inbox involvement; accepting/obtaining child admission unlocks General independently.

**Create child request** — from the parent's **NOW** surface or by promoting a General message. Promotion keeps the source bubble; a footer links to the published child when readable; a system **child created** notice records publication. One published child per source message.

**Parent reference on child** — when the viewer can read the parent under the one-edge rule, a navigable parent reference is shown; otherwise unavailable/tombstone wording with no actionable parent id or title leak.

### Authorization (discussion rows)

Who sees Discussion content:

- **General row (Request)** — author, stewards, and helpers explicitly admitted to the discussion (`room_access`). Offering help or receiving a forward does **not** admit by itself.
- **Child request cards** — effective admission to the **parent** request (same as listing/creating children). Cards use linked-detail visibility, not widened content read.
- **Child drafts** — author only until published.

Empty or blocked admission shows the admission placeholder. Item-participant union rules for semantic threads are retired.

### Navigation surfaces

| Window class | Behavior |
|--------------|----------|
| **Compact** / **regular** | Three tabs (NOW / Chat / People). **Chat** shows **General** inline — no pushed thread route. Child cards on NOW open normal beacon detail routes. |
| **Single pane** (not split) | A fixed top bar (compact 56 px) carries Back, the author's small avatar when they have a photo, the Request title on one ellipsized line (read out in full by screen readers) and the overflow menu. The tabs are **pinned** right under the top bar from the first paint; the active body fills the rest. The full detail header (status, title, metadata, gallery) lives **only** inside the Overview (NOW) scroll view, so it scrolls away with Overview while Discussion, Plan and People have no parent vertical scroll — the chat keeps its own list scroll and bottom composer. |
| **Expanded** (split, when General is accessible and the thread list has ever had rows) | Left: app bar + tab bar (**NOW** and **People** only — Chat is hidden because the conversation is permanently in the right pane); right: **General** (`BeaconRoomSurface`). Split latches once thread rows exist and does not collapse on a silent threads refresh. Unchanged by the single-pane layout: the top bar title stays empty and the left pane keeps the full detail header above its tabs. |
| **Embedded** (My Work pane) | Split follows **pane width**, not window class |

**URL contract** (`kQueryBeaconViewTab` wire values are unchanged — `threads` still selects the conversation):

| URL | Result |
|-----|--------|
| `/beacon/view/:id` | NOW |
| `?tab=now` | NOW |
| `?tab=threads` | Chat (split: room pane focused, NOW selected in the left tab bar) |
| `?tab=threads&thread=general` | Chat |
| `?tab=threads&message=<id>` | Chat, scrolled to the message |
| `?tab=people` | People |
| `?tab=people&people_tab_attention=1` | People + attention pulse |
| `?tab=log` | NOW + Activity sheet opened post-frame (legacy compat) |
| unknown / absent `tab` | NOW |
| `/beacon/view/:id/thread/general` | redirect → `?tab=threads&thread=general` |
| `/beacon/view/:id/thread/<legacy>` | redirect → Chat showing `beaconLegacyThreadUnavailable` |
| `?message=<id>` without `thread=` | canonicalized in-place to Chat + scroll |

**Redirect precedence** (one normalizer for cold deep links and warm `/thread/:id` redirects): (1) path `thread/:threadId` wins over query `thread=`; (2) a resolved thread id implies `tab=threads`, overriding incoming `tab=`; (3) a non-`general` thread id resolves to Chat + legacy-unavailable, even when `message=` is present; (4) `entry=` / `is_deep_link=` provenance parameters are preserved; (5) anything unrecognized falls through to NOW.

Child beacons use standard beacon routes, not thread ids.

### Per-thread unread

Unread counts for **General** appear on the **Chat** tab badge (`threadsTabUnreadCount`). Closed-thread unread may be stored but is excluded from the badge. Child request state does not inherit parent read watermarks; viewing a parent does not mark a child's General seen. Own messages do not count as unread. Read-to-bottom suppresses row unread optimistically until sync completes.

## Who'll take it?

In a writable Request or Post discussion, a **Who'll take it?** / **Кто возьмётся?**
ask (internal: baton) is its own discussion message (semantic marker 13), like a
poll. Any admitted participant can post it from the composer's attach menu, or
from the actions of another non-system message (the new message is then a reply
to it). The author privately asks 1–12 other admitted participants, with optional
priority tiers 1–3 (1 is highest; everyone starts at 1). The author can edit the
ask and the people asked, or cancel it, while answers are being collected. The
bubble takes no emoji reactions.

Each person asked receives an Activity receipt and a private card in the bubble,
and can answer **Can help** or **Can't help**. They can change their answer while
answers are being collected. **Can help** means availability; it does not mean the
person has already taken it.

### Together with…

A person who was asked and is not ready to take it alone can answer **Together
with…** / **Вместе с кем-то…**: they pick one other admitted participant (not
themselves and not the ask's author) with the existing single-select people
picker. The named person gets an Activity receipt and a card, **Join** or
**Can't**. Rules:

- The pair is exactly two people. One confirmed pair per person per ask; joining
  a new pair replaces the old one after a confirmation.
- Until the named person joins, the asked person's answer reads as waiting. If
  the named person declines or withdraws, only the asked person is told, and
  their answer goes back to waiting. The author never sees a decline.
- A confirmed pair is one entry for the author («A and X — can help together»),
  one entry in **Choose now**, and one entry for **Pick for me** within its tier.
  Choosing it selects both people; both get a **took it** receipt, and the
  shared line reads **{A} and {X} took it.**
- The named person is not a candidate unless the author also asked them. They
  never see other candidates, tiers, or other pairs. An asked person can name at
  most three distinct partners per ask.
- Joining is not taking it: only the author's selection is. It adds no
  obligation.

### Choosing and visibility

The author can **Choose now** as soon as someone has answered **Can help** (alone
or as a confirmed pair), even when other people are still waiting. They can
select an available person or pair who is still admitted, or use **Pick for me**
to pick randomly among available entries in the highest priority tier. When
everyone has answered, the author receives a prompt to choose; nobody is selected
automatically. With nobody available, the author can wait or cancel.

Visibility is private and depends on who is viewing the message:

- Only the author sees the candidate list, priority tiers, answers, waiting
  people, and whether everyone has answered. A pair appears only once confirmed.
- A candidate sees only their own answer (and their own partner), never other
  candidates, their own priority tier, or how many people were asked. After
  selection, their card says **You took it.**, **Someone else was selected. Thanks
  for offering.**, or **No longer needed.**
- A named partner sees only the invitation addressed to them and its outcome:
  never the author's list, tiers, counts, or other pairs. This is the
  partner-privacy rule.
- Everyone else in the discussion sees **Looking for someone to take it.** while
  answers are collected; after selection **{name} took it.** (or **{A} and {X}
  took it.**) and a small chip on the source message; after a cancel,
  **Cancelled.** None of them sees candidate lists, refusals, waiting people, or
  priority tiers.

Selection is final. After it, the author is offered a plan step for the taker
(for a pair: one step assigned to the asked person, naming the partner).
Cancelling is silent for the discussion except the **Cancelled.** line; candidates
and partners with an open answer see **No longer needed.** A cancelled ask allows
a new one; a selected one does not.

This is not a task: it adds no due date, progress status, obligation, or item in
My Work. Activity receipts are optional responses, not required actions. When
the work needs separate coordination, participants can create a child Request
themselves. Design: `docs/plans/baton-who-takes-it-plan.md` (rev 2) and
`docs/plans/baton-together-plan.md`.

## Read receipts

**Sender read receipts** on **General** show delivery/read state on **the viewer's own** messages only (pending, sent, read glyphs). They are separate from **Activity** / attention unread receipts and from the viewer's own **General** unread badge (`room_seen` / read-to-bottom).

| State | Meaning |
|-------|---------|
| **Pending** | Optimistic local send (`local:` id or still uploading) |
| **Sent** | On server; no peer watermark yet covers the message time (the viewer's own last-seen does not count) |
| **Read** | At least one **other discussion member** has a peer read watermark at or after the message time |

Peer read positions load from `beacon_room_seen` (General-only) via `BeaconRoomReadWatermarks`. Live updates use the realtime wire kind **`room_seen_peer`** (`seen_user_id`, `last_seen_at`); the client patches peer watermarks without refetching the message list.

Derivation uses per-user `last_seen_at` watermarks (excluding the viewer when computing **read**). System/hierarchy rows and peer-authored bubbles never show sender receipts.

**Leaving General:** disposing the discussion surface no longer unconditionally flushes the viewer's read position. `RoomCubit.close()` calls `markSeenNowIfNeeded(force: true)` only when the user was at the bottom of the list and no new inbound message arrived after that bottom snapshot.

Rollout is **server-first** (peer fan-out depends on migration `m0196` and the `room_seen_peer` publisher).

### General detail

General hosts the shared message composer and history: replies (same thread scope), @mentions, polls, attachments, facts, and plan interactions. **Hierarchy notices** (ancestor/child lifecycle, child created) render as centered system rows with typed payloads. Terminal parent/child statuses make General **read-only** for ordinary user writes; system notices still materialize from the delivery worker.

## Author has seen your offer

When the Request author or a steward opens People or an offer sheet, that moderator writes a per-moderator watermark in `beacon_people_seen`. An offer owner sees "Seen by author" when the latest author or steward watermark reaches the time their offer was created. This also covers earlier offers: the watermark tracks People viewing, not a separate read of each offer. Realtime wire event `people_seen` updates the offer state, and `bridge_attention_people_seen` marks the related Activity receipt seen.

Under D6, other helpers cannot see another offerer's seen state. This is not a General sender read receipt (`room_seen_peer`), and it is not an admission or fit decision. Rollout is server first: deploy migration `m0198` and the server publisher before the client.

## Discussion admission and membership

### Approved Post admission amendment (A2, A7)

This is the [Post feature contract](../plans/post-and-constellation-composer-plan.md), not release evidence. A **Post** (`beacon.kind = 1`) uses the same General-only room, called **Chat** / «Чат». Its content is the author's root message (`post_root_message_id`), including attachments and mentions.

For Posts only, an active inbound forward edge admits the recipient as an **addressee** (`role = 6`, `room_access = admitted` / 3) without a help offer or committer stake. General reads, history, mentions, realtime membership, and read receipts use that admission; block and room gates still apply. Cancelling the last active inbound edge revokes addressee admission, but voluntary **left** (5) survives cancellation and resend; reconciliation does not overwrite other participant roles. «Не интересно» leaves the Post; «Вернуть» explicitly reverses that choice.

A Request grows out of a Post by budding, not conversion: any current member of an open Post may create a child Request via «Оформить запрос» as many times as needed (an own message may optionally prefill the form), the Post keeps its `kind`, and the Post members at that moment become observers of the child Request (a snapshot; content yes, chat no). The author may invite co-members, who accept to become committers (two-confirmation admission). The invite step is the Forward picker in the `postBudInvite` profile (search, multi-select, per-person note, «via X»). Design: [`post-request-budding-design.md`](../plans/post-request-budding-design.md).

Post co-membership does not create `person_bond` or shared-context visibility (A7). Members may see one another inside the Post and open profiles, without gaining general mutual visibility or forwarding eligibility.

### Request admission

**Request admission** to the **discussion** is always **explicit** — offering help or receiving a direct forward does not automatically grant access. When the author **directly forwarded** the request to someone and they offer help, the offer is marked and sorted upward in People, but the author must still **Accept** explicitly before admission.

**Backup offers:** when the request signals **enough help**, additional offers are allowed as **backup** — secondary coordination without "offers awaiting author" pressure. Backup offers are never auto-activated.

**Remove from the discussion ≠ End participation:** removing someone revokes **discussion access only**; participation record and committer stake remain until **End participation** (or helper withdraws). **End participation** drops current stake while keeping historical acknowledgement. The UI must not conflate remove-from-discussion with ending participation.

## Fact visibility

Facts pinned on messages use **discussion-scoped** visibility boundaries — request-wide public vs **discussion only** — not per-thread isolation. Fact cards and visibility copy use **discussion** vocabulary.

**Facts on Posts.** A Post has facts too (pin, edit, list), with a single visibility: stored discussion-only, with no «Make public / private» action. Post facts are reached from the Post info sheet list, the pinned-message mark and the fact picker (there is no facts strip in the Chat). After a Post expires its facts are read-only but stay readable and copyable.

**Copies.** A member can copy a fact into another Request or Post (push: «Use in another Request or Post»; pull: the «Saved» tab, «All my facts» search in the fact picker, and «Pick from available» in the Add-fact menu (search is limited to facts the viewer may read, at most 30 rows, rate-limited by `FACT_SEARCH_RATE_MAX`); fork and budding checklists). A copy is a new fact at revision 1 and **always lands discussion-only**; widening is the existing «Make public» in the destination. At most one live copy per source per destination («Already there»). The source room learns nothing. Copies into a draft exist at once and are announced by one grouped chat line at publish; otherwise the line is «X brought a fact from another Request».

**Origin line.** Every reader of a copy sees a generic «Brought from another Request» / «…Post» line, never a title or names. Tapping it opens the source fact if the viewer may read it, else «The original isn't available to you». The source shows its current text; members of the source discussion also get «See the copied version» when it changed since the copy. See [ADR 0014](../adr/0014-fact-continuity.md).

## Forwarding

Forwarding passes the request along the trust graph. Each hop is visible to people on the path. Forwarding a Request does not grant discussion access by itself; the approved Post-only exception is described above. Parent-only hierarchy visibility does **not** allow forwarding a child.

The Forward candidate mini-profile may show one deterministic path through a
capped MeritRank graph snapshot. This is provenance from that bounded snapshot,
not a complete-network guarantee and not an explanation of why a person was
recommended. Candidate eligibility continues to come from the canonical mutual
visibility projection. People hidden from the viewer are removed before path
construction; a graph identity that can no longer be hydrated is shown only as
an unavailable person, without exposing its ID.

One active Forward surface owns the synchronous recipient-selection session.
Deselecting is always allowed; selecting re-resolves the current candidate and
availability before changing local state. Blocking is viewer-owned, and this
flow adds no cross-device or cross-session compare-and-swap. Server-side
Forward validation remains the final enforcement boundary.

## Realtime convergence

Discussion child lists and parent references subscribe to the `beacon_hierarchy` invalidation kind (alongside existing `room_message`, `participant`, etc.). Hints carry ids/events only; clients refetch authorized snapshots. Access loss evicts cached child cards without leaking content.

## Copy vocabulary (user-facing)

| Level | EN | RU |
|-------|----|----|
| Request | Request | запрос |
| Post (approved feature vocabulary) | Post | Пост |
| Post workspace | Chat | Чат |
| Whole workspace | discussion | обсуждение |
| One conversation | thread | тема |
| Built-in thread | General | Общее |
| Nested request | child request | дочерний запрос |

Internal code, storage, GraphQL, and routes retain **beacon** / **room** identifiers — see [`../../CONTEXT.md`](../../CONTEXT.md) and [`.cursor/rules/terminology.mdc`](../../.cursor/rules/terminology.mdc).

## Schema and server batch — 7.59.14

This batch (#765, #717, #719, #767) requires client **7.59.14**;
the server's baked minimum and the web bootstrap cache key match it.

- **Post invite receipts (#717):** accepting a Post invite produces a
  “shared a post” Activity receipt for both new and existing accounts.
- **Posts list provenance (#719):** summaries expose `forwardedById` and
  `forwardedByName` for the latest active inbound sender other than the
  author, when present. The client row shows the author and “via” sender.
- **Posts list previews (#767):** `lastMessageIsRoot` identifies the latest
  non-system message as the root by message identity (migration m0276).
  The client suppresses that repeated root preview; a distinct reply with
  identical text still appears.
- **Legacy blocked helpers (#765):** data migration m0275 unassigns live
  plan steps and clears pending plan-member state for legacy block-withdrawn
  helpers who no longer have discussion admission. Authors, stewards and
  still-admitted participants keep their assignments. This one-off repair
  creates no plan revision entry.
