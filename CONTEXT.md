# Tentura

Coordination product for **Requests** (internally: **Beacons**), request **discussions** (internally: `beacon_room`), and helpers.

## Terminology

**Post vocabulary and behavior (A1–A2, A7, shipped):** the following Post contracts come from the [Post + Constellation plan](docs/plans/post-and-constellation-composer-plan.md); the feature is released (flag on).

**Post** / **Пост** (internally: `beacon`, `kind = 1`) is an addressed conversation, never public or discoverable. **Request** / «запрос» remains `beacon.kind = 0`; no parallel Post table, entity, or route is introduced. A Post's **Chat** / «Чат» is its General-only room; its **root message** is the author's first room message, referenced by `post_root_message_id`.

**Post addressee** is `beacon_participant.role = 6`: an active inbound forward edge grants `room_access = admitted` (3), without helper stake. With no active inbound edge, addressee admission is revoked; voluntary **left** (5) survives cancellation and resend. Other participant roles are not rewritten. Request forwards do not admit.

**Post budding** (internal word; never user-facing copy) is how a Request grows out of a Post. It is not a conversion: a Post's `kind` is immutable, and any current member of an **open** Post may create a **child Request** (`parent_beacon_id` = the Post) via «Оформить запрос» as many times as they need (an own message may optionally prefill the form; others' messages cannot be quoted); that member becomes the Request's author, and the Post lives on. The **author invite** lets the author of the child Request invite fellow **co-members** of the Post (those who wrote or reacted may be invited even outside normal visibility/forwarding rules); at most one pending invite per author, invitee and Post. An invite is an offer in For You, not an obligation.

**Post members are observers of the child Request** (content yes, chat no): the **observer snapshot** is the set of Post members at the moment of budding, never topped up with later Post joiners. Observers may offer help through the normal path. Budding may leave a **closed Post** (`beacon.status = 6`) behind when the author chose to close it; otherwise the Post fades by its own activity window. Closing or cancelling the child Request leaves a hierarchy notice in the Post.

**Two-confirmation admission:** admission to a Request (room access + stake) needs exactly one confirmation from the author and one from the helper. An author invite (picking a person at budding) is the author's confirmation, so the invitee's «Принять» makes them a committer atomically; when a helper offers first, the author's accept is the second confirmation. A forward by the author is not a confirmation. Declining an invite is silent and costs no stake.

**Post membership is not a bond** (A7): co-membership in `kind = 1` does not create `person_bond`, forwarding eligibility, or shared-context visibility. Members can see each other inside the Post, open profiles, and add contacts; that does not widen the general mutual-visibility wall.

**Fact copy** is a new, independent fact created from another fact in another episode (Request or Post). It starts at revision 1 with only the copied text and images, always lands discussion-only, and is never synchronised with its source (ADR 0014).

**Fact origin** is the pointer from a copy to its direct source fact and revision (one hop, no chain). Readers see a generic line «Brought from another Request» / «…Post» with no source title or names; tapping it opens the source only if the viewer may read it, otherwise «The original isn't available to you».

**Saved fact** is a personal pointer (user id + fact id, cap 200) listed in the «Saved» tab of the fact picker. It shows the fact's current text under the viewer's current rights, or «No longer available». Picking one copies it into the current episode and quotes it in the message.

**All my facts** is the picker scope that searches every fact the viewer may read (their episodes plus saved facts; not a global index). **Pick from available** is the Add-fact menu item that opens the picker to copy such a fact into the current Request or Post.

| Layer | Primary object | Coordination workspace | Home nav branch (offers to you) |
|-------|----------------|------------------------|---------------------------------------|
| **User-facing** (UI, push, landing, l10n values) | **Request** / **Requests**; **Post** / **Posts** | **discussion** | **Activity** / «Активность» |
| **Internal** (code, DB, GraphQL, routes, technical docs) | **Beacon** / `beacon` | room / `beacon_room` | `inbox` |

**Request (internally: Beacon)** is a help need that can be forwarded, committed to, coordinated, and closed. **Discussion (internally: room)** is the private coordination workspace on a request — the collective space you are admitted to. On request detail the **Chat** tab (`labelBeaconTabChat` / «Чат») is the short tab-label form of that workspace; **discussion** / **обсуждение** remains the general noun elsewhere. One conversation inside it is a **thread** / **тема**; the built-in thread is **General** / **Общее** (the only public conversation on each request). Retired ask/promise/blocker coordination-item threads are no longer a product surface; nested child requests replaced that model (see **Beacon nesting** below).

**Questions** / «Вопросы» (internally: the Request **lobby**, `coordination_item` kind 7) is one conversation per Request, outside the discussion, where the people the Request was sent or forwarded to ask the author **before** offering help; the whole thread is public to that addressed audience. Offer help stays the commitment step. People who see the Request only through discoverability can read and write there only while the Request is open to them (open family; nothing from Final check or closing on, unlike recipients, who keep read-only access after close); they join the notification/realtime audience and get Questions unread only once they have written there, and Questions never admits them to the discussion. Recipients who answered "Can't help" and people who withdrew read but do not write. Access is one server policy (`questions_access_levels`); see [`docs/features/beacon_questions.md`](docs/features/beacon_questions.md).

**Activity (internally: inbox)** is the home-tab branch for **offers to you** — forwards you receive and network news — where reacting is optional. The nav label is l10n key `inbox` (`Activity` / «Активность»). Statement reviews and invitations to give feedback also appear in Activity. Updates about Requests you are already responsible for belong to **My desk**, not here (see **Responsibility split**).

**Forbidden:** a parallel `Request` domain entity, table, or route. User-visible copy must not say "beacon", "room", or "inbox"/"Inbox"/«Входящие» as product nouns — use l10n and `scripts/check-user-facing-terminology.sh`.

## Language

**Current line** (also **NOW**):
A short shared orientation string on a beacon’s room state: what is next, what is waited on, or the current coordination focus right now. Written directly on `BeaconRoomState`; the coordination-item Plan entity that used to mirror this text was retired.
_Avoid_: Plan (reserved for a future full checklist/route object).

## Relationships

- A **Beacon** has at most one **current line** on **BeaconRoomState** (room-private).

## Public web entry

**Public root (`/`)**:
The main entry URL on the public host. Shows the full product when a valid **browser session** exists; otherwise shows the invite-only **landing surface**.

**Browser session**:
Server-owned sign-in state carried by an HttpOnly cookie on the public host. Not the same as a device seed or a short-lived API bearer token.

**Sign-in methods** / «Входы и доступы»:
The credentials of one account, managed in Settings: Google, Telegram, email and recovery seed. Telegram asserts no contact, so it is never matched to an existing account; an unknown Telegram identity is asked before a new profile is made. See ADR 0003 and ADR 0016.

**Landing surface**:
Lightweight static HTML/JS for invite preview and sign-in entry (`/invite/…`, and `/` when signed out). Funnel observability uses an ephemeral `visit_id` until the user picks an auth method, then an `auth_attempt_id` per path (email / Google / Telegram / seed), joined across landing, client, and server Sentry projects — see ADR 0009.

**WASM surface**:
The Flutter web application (`/` when a session cookie is present; deep app routes always).

**Basic invite URL**:
The shareable public invite entry (`/invite/<code>`). It is the URL users copy,
share, and open from messages; it is not itself the signup or accept operation.

**Manual invite entry**:
A root-only convenience on signed-out `/` where a visitor pastes an invite link
or code; the landing normalizes it and redirects to the **basic invite URL**
without consuming the invite.

**Signup-with-invite route**:
The onboarding route (`/sign/up/<code>`) for a user who arrived from a **basic
invite URL** without an authenticated account/session. On native it shows the
register screen and the server consumes the invite during account creation; on
web it defers to the **landing surface** (which owns signup). The landing
starts **background WASM asset warmup** immediately on load (`app_preload.js`).

**Accept-invite route**:
The authenticated route (`/accept-invite/<code>`) for accepting a basic invite as
an existing, already-signed-in user who is not yet connected. This is the only
client route that mutates the social graph for invites, after the current account
is known and confirmation is complete. New users never use it (the server already
consumed their invite at signup).

**Flow reference**:
End-to-end routing (landing preview → WASM hash links → native deep links →
accept/signup) is documented in
[`docs/invite-signup-landing-flow.md`](docs/invite-signup-landing-flow.md).

**Docs index:** [`docs/README.md`](docs/README.md) · product orientation [`docs/Tentura_current_status_quo.md`](docs/Tentura_current_status_quo.md).

## Beacon lineage

**Lineage** (internal/domain term):
A directed beacon-to-beacon relationship recording that a beacon was created from a previously visible beacon. Carried by nullable `lineage_parent_beacon_id` (immediate source) and `lineage_root_beacon_id` (ultimate ancestor) on the beacon. Used as a single user's local memory of a previous similar event — not a global audience, group, channel, series, or recommendation system.
_Avoid (user-facing)_: fork, series, channel, subscription, audience, category, recurring.

**Create from this beacon** (user-facing action):
Copies a visible beacon's reusable content into a new draft and sets that draft's lineage pointers. Any user who can see a beacon (any non-deleted state, including your own and your own drafts) may do this. The resulting beacon shows a generic clickable reference ("Created from a previous beacon") that navigates to the parent beacon by id; the parent's title is never fetched/shown on the child. Internal mutation name `beaconFork` is acceptable; never surface "fork" in UI.

**Lineage forward suggestions** (subjective):
A single forwarding user's rules-based, explainable suggested targets derived only from that user's own visible memory across the lineage (their own forwards, positive reviews, private tags, and downstream help they routed). Computed per `(current_user_id, draft_beacon_id, lineage_parent_beacon_id)`; never stored as an objective beacon property and never a "best candidates" list.
_Avoid_: best candidates, audience, subscribers, customers, channel, campaign.

## Beacon nesting

**Nesting parent** (internal: `parent_beacon_id`):
An optional, immutable reference from a child beacon to its immediate published parent. Establishes a one-edge navigation and lifecycle-notification relationship only — **not** admission, membership, or shared authorization. Each child remains a normal beacon with its own owner, discussion admission, help offers, forwarding, review window, and trust attribution. Parentage is assigned only at creation (including private child drafts) and never changes; deleting a published parent preserves a structural tombstone while descendants keep independent lifecycles.
_Avoid_: conflating nesting with fork **lineage** (`lineage_parent_beacon_id` / `beaconFork`); treating parent admission as child admission; recursive parent/child content reads beyond one authorized edge.

**Child request** (user-facing):
A published beacon created under a parent, either promoted from a General message or created directly from the parent's Discussion surface. Appears as a child card on the parent for admitted parent viewers; opens through normal beacon routes. Parent-only viewers may see authorized child summary/detail via a separate **linked-detail** read predicate (`canReadLinkedDetail` / `beacon_can_read_linked_detail`) that does **not** widen canonical content read (`canReadContent`) — so hierarchy-only viewers cannot forward, offer help on, invite to, or fork the child.

**Hierarchy notice** (system message in General):
A durable, typed system row delivered when an ancestor or child request enters Wrapping up, Closed, Cancelled, or Deleted, or when a child is published from a source message. Rendered with generic system identity (nullable `author_id`); payloads carry structural ids only — never private ancestor content to viewers who lack independent parent admission.

**Realtime `beacon_hierarchy` wire kind**:
Lightweight invalidation hints (no projection data on the wire) telling already-authorized clients to refetch child-list and parent-reference projections. See `docs/contracts/realtime-entity-contract.json` and `DEV_GUIDELINES.md` § Realtime projection convergence.

## Beacon visibility & sharing

**Beacon visibility** (who can SEE a beacon's normal **content**):
A beacon's content is visible to viewer V iff any of:

- V is the **author**;
- V has an active (non-cancelled) **forward edge** as recipient;
- V is a **room-admitted participant** or active **help-offerer**;
- the beacon is **discoverable** (`is_discoverable`), in an active open-family status (`open`, `needsMoreHelp`, or `enoughHelp`), **published**, with a resolved author, and V is **mutually visible** with the author (symmetric peer predicate, global context `ctx = ''`);
- V is a member (author, steward, or room-admitted) of the request's immediate published parent (`contextChild`), or of some descendant such that the target is an ancestor (`contextAncestor`) — observer level only; see **Shared context** below.

**Drafts** are always author-only. **Deleted** beacons never expose normal content to non-authors; use generic tombstones only. **MeritRank is never a visibility gate by itself** — it participates only inside the symmetric mutual-visibility predicate and as the forwarding-candidate gate.

Discoverability widens the shared `beacon_can_read_content` wall on every surface that uses it (not Constellation-only). Discovery grants the same **content** reads and operation eligibility as a forward recipient (`offerHelp`, `forward`, invitation, fork — subject to existing operation-specific checks), but does **not** grant involvement visibility or **discussion admission** by itself. Actions taken while a beacon was discoverable (help offers, forwards, invites, forks) **outlive** later opt-out; already-served image URLs are **not revocable** by tightening SQL.

Implemented by `beacon_can_read_content` (migrations **m0136** body + **m0162** discoverability clause, symmetric visibility **m0161**, column **m0160**, discoverability cache **m0163a**, field edges **m0163**). Evidence: [`docs/plans/constellation-implementation-journal.md`](docs/plans/constellation-implementation-journal.md) § *UNIT 01 — visibility evidence* and UNIT 05 journal entry.

_Avoid_: treating a beacon id/URL as a read capability; using MeritRank score or path distance alone to decide who can read a beacon; conflating field membership with forwarding endorsement.

**Shared context** (hierarchy observer access, issue #146):
Membership (level ≤1) on request N grants observer read on every immediate child of N and every ancestor of N, via `contextChild` / `contextAncestor` in `beacon_can_read_content` / `BeaconAccessPolicy`. Context observers may apply, forward, invite, and fork like other level-2 viewers (D2); they do not get discussion, Plan, or involvement visibility unless separately admitted or involved. They **do** see admitted helpers (content-audience right). Grants last while membership on N holds (D5, D6); blocks override (D8). **Co-participant bond:** two members of the same open-family or `reviewOpen` request are mutually visible as people (`person_bond` / server `person_visibility`) until the request leaves that window or membership ends (D3); the bond never feeds discoverability or D11 — only trust visibility does (D4).
The shipped Post amendment restricts co-participant bonds and shared-context membership to Requests (`kind = 0`); Post membership is excluded (A7).
_Avoid_: treating parentage as admission; expecting discovery to open because you worked together on another request.

**Involvement visibility** (who can see WHO is involved):
The forwarder chain, "not interested" rejections, help-offerers, watchers, and onward-forwarders of a non-deleted beacon are visible to **involved** users only (author + anyone on a forward edge + help-offerers/room participants).

**Admitted helpers** (separate from involvement):
Viewers with content access (level ≤ 2) may list **who is already admitted as a helper** (`room_access = 3`, not author) via `canReadAdmittedHelpers` / `beacon_admitted_helper` (m0174). Face piles and the observer Active helpers fold use this projection. Offer notes, unacked applicants, forwards, Chat, and Plan stay behind involvement / membership gates.

**Beacon invite** (single-use share):
A "Share / QR" action on a beacon mints a **single-use** `invitation` row carrying that `beacon_id` (7-day TTL, revocable before use, consumed on accept). The invite code is a separate preview capability, not general beacon visibility: raw `beacon_by_pk` remains denied until the invite is accepted. The **sharer** is whoever generated the link (author or an onward forwarder); their own inbound forward edge is the **parent** for chain integrity. Accepting always materializes a **forward edge** sharer→invitee (invitee becomes an involved recipient: can see / commit / forward while lifecycle permits, and appears in the forward graph). A **new** user who signs up via the link also gets **mutual friendship** with the sharer; an **existing** user gets beacon access only (no forced friendship).
_Avoid_: the legacy raw `/shared/view?id=B…` link that exposed a world-readable beacon view; multi-use beacon share links.

**Beacon-invite tracking**:
Beacon invites are tracked in the **Friends → Invitations** surface, split into a **People** subsection (plain Tentura invites) and a **Beacon invites** subsection (grouped by beacon, showing beacon title + target). The beacon's share sheet also lists/regenerates that beacon's own pending links.

## Room coordination UI

**General-only discussion**:
The product exposes only the **General** thread per request inside the discussion (Request **Questions** is a separate scope outside it, see Terminology). Other server thread machinery for scoped rows remains dormant; ask/promise/blocker coordination-item threads and their public mutations are retired, and the coordination-item Plan/plan-step endpoints are fully removed (NOW is written directly on `BeaconRoomState`, see **Current line** above). Facts, replies, mentions, polls, and attachments continue through General.

**Child-request promotion** (from General):
An admitted participant may promote a General message into a **child request** draft (or create a child directly). The source message keeps its bubble; a compact **child-request footer** on eligible messages links to the published child when readable. A separate **child created** hierarchy notice row records publication (`system_message_kind` + `system_payload.sourceMessageId`). One published child per source message; concurrent promotion resolves to the existing child.

**Hierarchy notice** (system row in General):
Centered system timeline chrome for ancestor/child lifecycle transitions (Wrapping up, Closed, Cancelled, Deleted) and child creation. Authored with nullable `author_id` and typed payload — no private ancestor title/body to viewers who are child-only participants.

## Beacon lifecycle

**Close** (author intent):
The author declaring a beacon **done / wrapped up** (a successful or neutral end of the work). Distinct from **Cancel**. Whether closing finalizes immediately or opens a **review window** depends on whether the beacon **ever had an acknowledged committer** (`everHadCommitter`), not on how many committers are active at close time. Never labels the result "cancelled".
_Avoid_: using "close" to mean "abandon"; conflating the close *intent* with the committer-count *mechanics*.

**Cancel** (author intent):
The author **calling the beacon off / retracting** it — an explicit abandon. A separate, deliberate action from **Close**, never auto-derived from committer count. Produces a distinct "cancelled" outcome. Offered **only when the request never had an acknowledged committer** (`everHadCommitter == false`): once anyone was ever acknowledged (see **Committer** / **Commitment facts**), the author's sole end-path is **Close** → **Wrapping up** (participants are owed their review), so a beacon that ever had a committer cannot be unilaterally cancelled.
_Avoid_: deriving "cancelled" automatically from no committers; offering Cancel once a committer was ever acknowledged or during Wrapping up.

**Committer**:
A non-author user whose help offer the author has **acknowledged** (`useful` or `needCoordination`) and who **currently holds stake** — derived from append-only **commitment facts** (see **Commitment facts**), not from a mutable coordination row alone. Historical truth uses `everAcknowledged`: an acknowledgement counts unless the helper withdrew within the **24-hour grace period** with **no intervening commitment event** between acknowledgement and withdraw (any other event — e.g. author softened the response, removed from the discussion — closes the grace window, so a later withdraw still leaves a permanent committer record). A user with `everAcknowledged == true` but no current stake is a **Former committer**: still counts for Cancel/Delete gating and review participation, but does **not** block **Close now** and is not counted among current committers for open-family mechanics.
_Assumption_: acknowledging response types = {`useful`, `needCoordination`}.
_Avoid_: treating a withdrawn or released helper as if they were never acknowledged; counting unacknowledged/rejected offers as committers; inferring stake from `response_type` alone after exit/release.

**Former committer**:
A non-author who was **ever acknowledged** but no longer has **current stake** (withdrew outside grace, author ended participation, block cleanup, etc.). Included in the review window with role `formerCommitter`; same evaluation visibility as an active committer. Does **not** block **Close now**; still prevents **Cancel** and **Delete** on published beacons.

**Closed** (outcome state):
A beacon the author **Closed** and is now done. Reached either immediately (Close with no committers) or after the review window ends. A single "done" outcome — the user-facing label does **not** distinguish whether a review happened.
_Avoid_: separate user-facing names for "closed without review" vs "closed after review".

**Cancelled** (outcome state):
A beacon the author explicitly **Cancelled** (called off). Only reached via the **Cancel** intent, never from committer count.

**Wrapping up** (status; internal `reviewOpen` / state 5):
User-facing label (U094): EN "Final check", RU «Подводим итоги»; actions that start it say "Start final check". "Wrapping up" is the internal name only and no longer appears in the app's copy.
The in-between after the author **Closes** a beacon that **ever had an acknowledged committer** (`everHadCommitter == true`): a time-boxed countdown (default 7 days) during which participants reflect/evaluate and the author can still post updates and edit, but **no new help offers and no forwarding**. Ends by moving to **Closed**. Shown with a countdown banner that states the rules. Opens even if all current committers have since left — historical acknowledgement is enough.
_Avoid_: "Review open" (opaque), or wording that implies moderation/approval gating; requiring a currently active committer to open the window.

**Close now** (early close during Wrapping up):
An author action available only when every **required reviewer** has **sent** their review package (per-user review status = finished/sent). **Required reviewers = the author + current committers only**; **former committers** do not block. **Forwarders do not leave reviews** (they may still be reviewed on path as subjects). It skips the remaining countdown and moves the beacon to **Closed**. Also triggers automatically when all required reviewers have sent. Disabled (with explanation) while a required current committer or the author still has an unsent package. Distinct from extending or reopening.
_Avoid_: an unconditional early-close button; letting a former committer block Close now; closing while a **current** committer still has their review unsent.

**Extend review** (author action during Wrapping up):
Adds another 7 days to the countdown. Allowed at most **twice**. Additive and low-risk — no confirmation; the UI shows extensions remaining and the new close date.

**Reopen** (author action during Wrapping up):
Returns the beacon to **Open**, discarding the review window and its scaffolding and reverting the inbox/activity tombstones the close fired. Strong confirmation ("returns to Open and discards current review progress"). Allowed **at most once** per review window (`kMaxReviewReopens = 1`).

**Deleted** (removal state):
A beacon removed via Delete — not an outcome. **Delete is gated by stakes:** a beacon that **ever had an acknowledged committer** can never be deleted (the author uses **Archive** to clear it from their own desk). There is **no** separate gate on "material work in the room" — the Request admission invariant ordinarily ties non-steward access to acknowledgement; Post addressees retained after conversion are the approved stake-free exception (see **Commitment facts**). A bare offer-then-withdraw with no author acknowledgment (including withdraw inside the 24-hour grace) does NOT lock Delete. Drafts are destroyed permanently (hard delete: row + images). A published beacon that **never** had an acknowledged committer becomes a soft-deleted tombstone (state 2) for people who saw it.
_Avoid_: deleting a beacon that ever had an acknowledged committer; locking Delete on unacknowledged/rejected offers or grace-period exits; treating Delete as a universal escape hatch that bypasses committer stake.

## Commitment facts

Participation truth for help offers is stored in append-only **`beacon_commitment_event`** rows (one event per fact; facts are **only ever added, never erased**). Three axes must not be conflated:

| Axis | Meaning | Property |
|------|---------|----------|
| **A. Room access** | Whether the person may use the discussion (`room_access`) | Reversible (remove/readmit) |
| **B. Current stake** | Who is actively in the work now | Reversible (withdraw, release, re-acknowledge) |
| **C. Historical truth** | "The author acknowledged this person's contribution" | Append-only (`everAcknowledged`) |

Pure predicates (`everAcknowledged`, `currentStakeState`, `hasCurrentStake`) derive gates and review composition from event history. Clients also read a denormalized **`stake_state`** projection on `beacon_help_offer` for display only — it is **never** an input for gates. **Request admission invariant:** non-author, non-steward discussion access is granted only together with an acknowledging author response (`useful` / `needCoordination`); stewards are a deliberate exception with room access but no committer stake. The shipped Post amendment adds forward-admitted addressees and preserves their stake-free access after conversion (see **Post addressee** above). Full event kinds, grace algorithm, and implementation phases: [`docs/archive/plans/commitment-truth-rework-plan.md`](docs/archive/plans/commitment-truth-rework-plan.md).

## My desk (My Work)

**My desk** (user-facing; l10n `myWork`):
The signed-in user's work tab — beacons they **authored**, **help-offered** on, or hold a **live obligation** on, with filters and sort — together with **all updates about those beacons**, shown on their cards. Not the public beacon catalog or another user's profile beacons.
_Avoid_: mixing with **Activity** (offers to you; internally `inbox`).

**Responsibility split** (My desk vs Activity):
The home tabs divide information by *responsibility*, not by object type. A beacon is in the viewer's **responsibility scope** when they authored it (any status except draft, **archived included**), hold an active help offer on it, or hold a live obligation on it. A notification receipt about a beacon in scope belongs to **My desk**; everything else addressed to the viewer belongs to **Activity**. Scope is evaluated when the receipt is read, never stored: offering help moves a forwarded request from Activity to My desk, and withdrawing moves it back. On overlap, My desk wins. Contract: [`docs/features/request-attention.md`](docs/features/request-attention.md); shipped split: [`docs/plans/work-activity-redesign-plan.md`](docs/plans/work-activity-redesign-plan.md).
_Avoid_: showing a receipt about an in-scope beacon on Activity; rendering receipt rows on My desk instead of on the beacon's card; naming this concept `destination_kind` (that column is the deep-link target kind).

**Needs you** / «Требует вас» (My desk section):
Cards with at least one **live obligation** (`requires_action` and unsettled), shown first. The section count and the My desk nav badge count individual obligation **receipts**, not beacons.

**Recent** (My desk sort, internal `MyWorkSort.recent`; "Newest first" / «Сначала новые»):
Inside each section (after the Needs-you zone and the attention tiers), cards are ordered by the Request's **last activity for the viewer**, newest first: the later of when it entered the desk and the latest General message or system line, next-step edit, logged event (status change, plan, fact, admission, removal) and — for the author or a steward only — new help offer. Room members get the room-side part; everybody gets the public logged events. Reading never moves it, and nothing in **Questions** does (a Questions message has `thread_item_id`, and Questions writes no event). A **child request** whose parent is listed in the same section sits indented right under it; the family takes the place of its most active member (#487, #525).
_Avoid_: ordering by `Beacon.updatedAt` or by attention receipts (a dot moves nothing); letting Questions activity reorder the desk.

**For you** / «Для вас» (Activity section):
The pinned zone at the top of Activity: every **unanswered forward** (Inbox `needsMe`, beacon not in scope) plus fresh pending invite prompts. An unanswered forward stays pinned regardless of age. Once acted on (offer help, forward, watch, dismiss), it drops to its **chronological place** (`effectiveActivityAt`) in the stream as a row showing the outcome. A request closed or deleted before the viewer answered is one such outcome, not a separate tombstone section.
_Avoid_: «Предложения» / "Offers" as an Activity label — it collides with **help offer** («предложение помощи»); obligation wording such as «ждут вашего ответа» / "need your response" — reacting to an offer is optional.

**Notification history** / «История уведомлений»:
A secondary screen reached from Activity's overflow menu: the global chronological receipt list across both tabs, with All / Unread and search. Not a primary surface of either tab.

**Obligation** / «требует действия» (`requires_action`, unsettled):
An event where somebody is waiting on the viewer. Shown as a **numeric** badge on the Request card, the **Needs you** section and the My desk nav icon (counting receipts, not Requests). It has no dismiss control: it carries a **CTA that captures a decision** (a sheet asking for a choice or an input) and leaves only when the underlying domain transition happens, or when it expires/is cancelled — in which case it is replaced by an optional update explaining the drop. Obligations exist only on My desk: holding one is itself a reason the Request is there. Contract: [`docs/features/request-attention.md`](docs/features/request-attention.md).
_Avoid_: a bare "Done" button — nothing in the product can be honestly resolved by acknowledgment; promoting mandatory-delivery notifications into obligations; classifying by event type alone (a help offer obliges the author and merely informs everybody else); letting an obligation disappear with no explanation.

**Optional update**:
An informational event about a Request. Shown as a **dot**, never counted. Cleared by an explicit **×**, or by opening the Request (which clears a snapshot taken at open, after it successfully displays). Never cleared by scrolling, rebuilding, switching tabs or background refresh.
_Avoid_: using "seen" as storage for "cleared" — reading, clearing and settling are three independent states, and reading never clears.

**Dismiss all** (For you):
A surface-level sweep that clears every row carrying its own × — optional updates, answered-forward outcome rows, non-Request notices — across the whole authorized surface, including pages not yet loaded. It never applies a decision on the viewer's behalf: unanswered forwards, pending prompts and obligations are left untouched. Consequently a *cleared* For you may still show its pinned decision zone.
_Avoid_: a sweep that silently rejects forwards or skips prompts; clearing only what happens to be loaded on screen; celebrating "all clear" while decisions are pending, offline, or after a partial sweep.

**Outcome row** / tombstone (For you):
The dated row an answered forward leaves in the stream («Ты помогаешь», «Смотришь», «Не интересно»). Non-bumping, non-grouped, no sub-cards, no dot — and always **dismissible**, otherwise the surface can never reach zero. "You're helping" is the one deliberate exception to one-Request-one-surface: live attention is on My desk while the trace stays in For you.
_Avoid_: leaving any outcome kind without a × (today `helping`/`watching` have none — a known defect).

**Active filter** (default):
Non-archived cards (excluding **drafts** and deleted). Beacons of any lifecycle the user has not archived — including review-window and finished beacons — appear here until the user archives them.
_Avoid_: using "active" to mean only `lifecycle.open`; review-window and finished beacons remain here until archived.

**All filter** (non-archived superset):
Every non-archived card: active + **drafts** + help-offered/active authored rows from the init fetch. Placed in the filter menu after role-specific filters and before **Archived**.

**Drafts filter**:
Authored beacons in `draft` lifecycle only (`authoredDraft` card kind).

**Archived** (per-user flag):
A **per-user** filing flag, **orthogonal to lifecycle**. Any user may archive any beacon they can see, for themselves only; default is **not archived**. Archiving moves the beacon into that user's **Archived** filter. **Closing does not auto-archive** — a closed beacon stays in **Active** until the user archives it themselves (issue #108). Server-persisted per user; affects My desk sectioning only.
_Avoid_: equating "archived" with any `lifecycle` state (closed/cancelled/review-complete); auto-moving closed beacons into Archived.

**Archived filter**:
The user's own archived beacons (any lifecycle), lazy-fetched. Separate from active/all/drafts.

**Archived count hint**:
Deduped count of the user's archived beacon ids from the init query, shown before the lazy archive fetch completes. Used for empty-state shortcuts only when count > 0.

**Draft count** (UI):
Count of draft cards from the init fetch; empty-state shortcut only when count > 0.

**Finished card** (My desk):
A My desk card for a **Closed** or **Cancelled** beacon the user has **not** archived. Appears in **Active** and **All** (not only Archived), ranked at a bottom tier so live work stays on top, with a design-system **status indicator** (icon + "Closed"/"Cancelled"/"review closed" label as appropriate, never color-only, never a `Chip`/pill) and a one-tap **Archive** CTA. Closing does **not** move the card to Archived — the user must archive explicitly. A persistent helper line under the Finished section header explains that finished requests stay here until you archive them.
_Avoid_: routing finished-but-unarchived beacons into the Archived filter; auto-archiving on close; interleaving them with live work by recency.
