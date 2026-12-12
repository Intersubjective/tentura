# Tentura — current status quo of design and decisions

This document compresses the **current shipped product direction** of Tentura. It supersedes older feed-centric, context-centric, and plan/journal docs where they conflict with the points below.

**Feature-level specs:** [`features/beacon_room.md`](features/beacon_room.md), [`watching-mechanism.md`](watching-mechanism.md), [`beacon-evaluation-principles.md`](beacon-evaluation-principles.md).

## 1. Core reframe

Tentura is not a social network, public forum, or reputation-driven feed. It is a graph-native coordination substrate whose job is to keep the social fabric continuous without overheating it.

The strategic shift is away from maximizing connectivity and engagement. The target is **selective percolation**: enough connectivity for help, discovery, and coordination to propagate, with inhibitors against redundant closure, corridor concentration, broker capture, and a single public stage.

Working metaphor: **reactor, not bomb**.

## 2. Main design axioms

- **No public feed.** No common stage where everything competes for visibility.
- **No global reputation score.** MeritRank is subjective and procedural, not a public status ladder.
- **No automatic connectivity maximization.** Preserve useful paths; do not maximize ties.
- **Selective visibility over universal visibility.** Scoped, relational, path-dependent.
- **Local memory over global social truth.** Continuity without a dossier machine.
  **Shared placeholder amendment.** Each shared placeholder is an entry in an attributed,
  owner-authored list of people the owner vouches for. Shared projections are limited to
  the display name, ties, and owner attribution. [D10 and D27](plans/issue-781-phantoms-architecture.md#1-decisions).
- **Protocols over discourse.** Coordination objects with explicit state transitions, not open-ended discussion.

## 3. Decisive simplification (v1)

Older iterations assumed feed/discovery, comments, contexts, and broad social-network behavior. The current direction rejects that.

> Tentura v1 is a **feedless, inbox- and field-driven, MR-scoped human relay system for requests**.

- Not Twitter/Facebook/Reddit.
- Virality is not the main primitive.
- Discovery is secondary and bounded.
- **Forwarding** matters more than posting.
- **Coordination state** matters more than discussion volume.

**Post amendment (A1, shipped):** the Post + Constellation feature extends this direction to addressed **Posts** as well as Requests. A Post is not public, discoverable, or a feed item. The feature **has shipped** (release step V: flag on); the full contract and the as-built steps are in [`plans/post-and-constellation-composer-plan.md`](plans/post-and-constellation-composer-plan.md) and [`plans/post-implementation-steps.md`](plans/post-implementation-steps.md).

## 4. v1 object model

### 4.1 Beacon is the only first-class object

For v1, **beacon** is the only primary object: a request/need/task that can be forwarded, committed to, coordinated in a **discussion** (internally: room), closed, and optionally nested under a parent via `parent_beacon_id`. Nesting is independent of fork **lineage** (`beaconFork` / `lineage_parent_beacon_id`).

With the shipped Post amendment, `beacon` remains the only primary table/entity, with **Request** (`kind = 0`) and **Post** (`kind = 1`). A Post's content is the author's first General room message (the **root message**, `post_root_message_id`), including attachments and mentions; it has no separate title/description. Its workspace is **Chat** / «Чат». An active inbound forward edge admits a Post addressee without helper stake; Request admission remains explicit. Post membership does not create `person_bond` (A7). A Request grows out of a Post by **budding**, not by conversion: any current member of an open Post may create a child Request (`parent_beacon_id`) as many times as needed (own message optional for form prefill only), the Post keeps its `kind` and lives on (or is closed, status 6), and the Post members at that moment become observers of the child Request (snapshot, content but no chat); the author may invite co-members, and admission needs two confirmations (author and helper). See [`post-request-budding-design.md`](plans/post-request-budding-design.md), which replaces the #250 proposal. Public comments and global 1:1 chat remain out of scope.

### 4.2 Explicitly out of scope for v1

Deferred (not rejected in principle):

- groups and membership machinery as a primary surface;
- governance roles and constitutional processes;
- treasury / fund logic;
- appeals / jury / steward systems at scale;
- care-thread machinery as a first-class object;
- signal/case/probe split as separate objects;
- **comments** under beacons;
- public reputation surfaces;
- **global 1:1 chat** as a product surface;
- **Registry / Group** home tab.

## 5. v1 surface model (as shipped)

**Home** bottom navigation — default tab **My Work**:

| Tab | Meaning |
|-----|---------|
| **My Work** | Beacons I authored and/or offered help on |
| **Inbox** | Forwarded to me — triage, watching, and attention receipts |
| **Constellation** | Discoverable field of active requests among mutually visible peers |
| **Friends** | Network / forward targets |
| **Profile** | Capabilities, settings, account |

**Inbox** = push (items brought to me). **My Work** = pull on **my** responsibility. **Constellation** = pull on the relational field (nobody chose me; I am looking).

**Inbox tabs:** **Needs me** (triage), **Watching** (passive follow), and **Receipts** (attention history folded from the retired Updates tab). **Not for me** lives in an **archive**, not a third tab.

There is **no** ranked feed, **no** Registry/Group tab, **no** standalone chat tab.

## 6. Relay model

### 6.1 Manual forwarding

- Person-to-person, one or many recipients.
- Each forward carries a **personal note**.
- Forward chain visible in beacon context.
- Recipients see **scoped involvement** on the forward screen (committed, declined, watching, already forwarded, etc.).

**Manual relay with shared request-state awareness** — not central auto-routing.

### 6.2 Broadcast

Targeted forwarding is default. Broadcast is escalation, not the norm.

## 7. Inbox vs My Work

- **Inbox** — may need my action, or I am **Watching** without owning execution.
- **My Work** — I **authored** and/or **offered help**.

Offering help moves responsibility into My Work logic. This split prevents collapse into a passive feed.

**Field membership and held-request state are independent (D16).** A request can appear in Constellation while already held — authored by ego, offered on, forwarded, or joined as a participant — with held state annotated rather than hidden. Actions derive from real involvement state, not from discoverability alone.

On **help-offered** My Work cards, the helper sees an **offer-response state** derived from the display-only `stake_state` projection (awaiting author / accepted / declined / softened / participation ended / exited / closed without response) — not from inventing state out of `response_type` alone after exit or release.

**Closing does not archive.** A closed or cancelled card stays in **Active** with a finished-status indicator and an **Archive** CTA until the user files it (issue #108). **Cancel** and **Delete** are unavailable once the request **ever had an acknowledged committer**; the desk path is **Close** → review (if owed) → **Archive**.

**Watching** — triaged passive follow; not a third primary card action beside Forward / Not for me. See [`watching-mechanism.md`](watching-mechanism.md).

**Before-response tombstones** — when a beacon closes before I took an explicit stance, the app preserves “never chose” truth. See [`before-response-terminal-tombstone.md`](before-response-terminal-tombstone.md).

## 8. Commit and coordination (open beacon)

### 8.1 Commit is open by default

A **help offer** is a public, explicit action with a note — willingness to act, not mere interest. **Withdraw** is explicit while the request is still in the **open family**; it is **forbidden during Wrapping up** (participation already closed by the author's Close — skip review instead). Withdraw records an append-only commitment fact (it does not erase acknowledgement history). After withdraw on an open request, the system may place the helper in **Watching**.

### 8.2 Overcommit = coordination, not gatekeeping

The author signals **coverage/fit** via beacon status and **per-offer responses** — not approval/rejection of people. The author **accepts or declines a help offer** (the proposal), not the person. Declining requires a **reason** and is **private** to the offerer.

**Request Chat admission is always explicit** — offering help or receiving a direct forward does **not** auto-admit. Accepting with an acknowledging response (`useful` / `needCoordination`) grants Chat access together with committer stake. The approved Post-only forward-admission exception is described in §4.1.

Status includes phases such as: no offers yet, coordinating the plan, more/different help needed, enough help in motion. Unreviewed offers stay on the author's YOU/ACT (`Review offers`), not the shared STATUS line.

At **enough help**, new offers are **not blocked** — they are submitted as **backup offers** (secondary coordination; the primary public action for uninvolved viewers becomes **Offer as backup**, with **Forward** available as a persistent secondary control in Request chrome). The author coordinates openly across primary and backup offers.

### 8.3 Request detail + discussion

Request detail: **Discussion**, **People**, **Log** + coordination header (STATUS / NOW / YOU / ACT).

**Discussion** — workspace for admitted helpers: **General** (the only public conversation), child request cards, hierarchy notices, messages, plans, facts, replies, mentions, and polls. Ask/promise/blocker coordination-item threads are retired. Discussion-private content does not leak to non-members on public request surfaces. Separately, **Questions** lets the people a Request was sent to ask the author before offering help (public to that audience); see [`features/beacon_questions.md`](features/beacon_questions.md). Child General requires independent admission; parent admission alone does not grant it. See [`features/beacon_room.md`](features/beacon_room.md).

**Remove from chat ≠ End participation** — revoke Chat access without erasing stake history; ending participation is a separate author action (`releaseCommitment`). Vocabulary and gates: [`../CONTEXT.md`](../CONTEXT.md) § Beacon lifecycle / Commitment facts.

**Facts continue across episodes.** Facts exist on Posts as well as Requests (one visibility, discussion-only). A member can **copy** a fact into another Request or Post; the copy is independent, starts at revision 1, lands discussion-only and carries a generic **origin** line. Members can also keep **saved facts** (personal pointers) and pick them from the chat's «Saved» tab; the fact picker also searches «All my facts», and «Add fact» offers «Pick from available» (#1288). Fork and budding offer a «Facts to bring» checklist. Rationale: [`adr/0014-fact-continuity.md`](adr/0014-fact-continuity.md); room rules: [`features/beacon_room.md`](features/beacon_room.md) § Fact visibility.

**No comment thread** on the beacon — deliberate anti-forum stance.

### 8.4 Participation truth

Participation is three independent axes: **room access** (reversible), **current stake** (reversible), and **historical acknowledgement** (append-only). Gates (Cancel, Delete, review composition, Close now) use ever-acknowledged history with a **24-hour grace** on silent withdraw — not “who is active right now.” See [`../CONTEXT.md`](../CONTEXT.md) § Commitment facts.

## 9. Post-close review

Framing: **“Acknowledge contributions / Close the loop”** — not public 360° review.

- Opens after **successful author closure** when the beacon **ever had an acknowledged committer**; bounded **review window**.
- **Former committers** (ever acknowledged, no longer holding current stake) are included in the review window; a departed participant does **not** block **Close now**.
- Role-specific prompts for evaluators (author / helper). Path forwarders may be **reviewed** as subjects; they do **not** leave reviews.
- Reviews are **pairwise-private**: after closure, the evaluated person sees the reviewer's name, exact impact, optional capability acknowledgements, note, and compatible legacy reasons. They are never public or visible to unrelated participants.
- **No basis to judge** remains explicit. All five impact choices may be saved without a new reason; legacy reason tags remain compatible when present.
- Principles and no-go rules: [`beacon-evaluation-principles.md`](beacon-evaluation-principles.md).

Contest/dispute flows in principles are **north-star safeguards**; full contest UX may trail closure/review v1.

## 10. MeritRank (current interpretation)

**Not:** public rank, office legitimacy, universal goodness score.

**Is:** hidden procedural layer affecting who I see, who I can forward to, routing weight, queue ordering, and local trust calibration after closure.

> MR affects **scope, friction, routing, and evidentiary weight**, not sovereign power.

Users can override MR-derived recommendations with scoped consequences.

## 11. Visibility

Forwarding does **not** create general social visibility. Visibility is bounded by MR — specifically by **mutual visibility** (`person_visibility_peers.is_mutually_visible`): each direction must be satisfied, by explicit trust *or* by a positive MeritRank score, and **both** directions must hold. It is **not** bounded by relation to a specific beacon or forward path.

**Discoverability is opt-out (active).** An active, published request is discoverable by everyone mutually visible with its author unless the author disables discoverability for that beacon (`is_discoverable`). Discovery confers the same **content** reads and operation eligibility as receiving a forward. Since m0280 (#776), qualifying discovery also grants Request involvement reads. Discussion admission and private help-offer messages remain separately gated. Discovery is a *field* property, not a *path* property: seeing a request says nothing about who forwarded it and implies no endorsement or causal credit. Activated by migrations **m0160** (`is_discoverable`), **m0161** (symmetric `person_are_mutually_visible`), **m0162** (read-wall discoverability clause), and **m0163** (`constellation_trust_edges`). See [`plans/constellation-edge-semantics.md`](plans/constellation-edge-semantics.md) D4/D11/D14 and [`features/constellation.md`](features/constellation.md).

Anti-pattern: “I saw content, therefore a social tie was created.”

## 12. Longer-term ontology (not v1)

Signal / Case / Probe / Care Thread remain conceptual north stars. v1 **compresses** into beacon + General-only discussion coordination, with optional nested child requests.

Repair loop: `NEED → RELAY → COMMIT → VERIFY → CLOSE`.

Morphogenesis loop (`AIM → PROBE → CANONIZE`) is strategic context, **not v1 commitment**.

## 13. Go-to-market wedge

**Replace chat chaos with trusted relay for scarce local help, tools, and time** — not “a new social network.”

Good early environments: neighborhood chats, cohousing/campus, repair/maker circles.

## 14. Explicit unresolved questions

- Balance between continuous fabric and bounded execution contexts;
- Constellation field semantics, residual gaps, and path explanation — see [`plans/constellation-edge-semantics.md`](plans/constellation-edge-semantics.md) and [`features/constellation.md`](features/constellation.md);
- Anti-lock-in damping;
- Treasury across resource classes;
- When/if beacon splits into richer ontology objects;
- Full evaluation contest UX vs principles-only safeguards.

## 15. Superseded assumptions

Treat as legacy unless deliberately revived:

- main **feed** as primary surface;
- **Registry/Group** tab;
- **comments** as default substrate;
- **contexts** as v1 organizing abstraction;
- visible social ranking / quote surfaces;
- **1:1 chat** as core product;
- forwarding as ordinary content distribution;
- separate `coordination_status` field (merged into unified **beacon status** in product copy).

## 16. Short version

> Feedless, inbox- and field-driven, MR-scoped human relay for requests: manual forwarding, relational visibility, open help offers, overcommit solved through coordination metadata and General discussion work (plus nested child requests where needed), closure producing private contribution traces, MeritRank hidden as procedural routing — with request detail (Discussion/People/Log), admitted **discussion** for execution coordination, and **Constellation** as the bounded relational field of discoverable opportunities.
