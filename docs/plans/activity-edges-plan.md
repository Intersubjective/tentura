# Activity edges on the Field: implementation plan

Status: revision 2, 2026-12-22. The owner has accepted the design. Revision 1 got a NO GO from the Astra review; section 10 lists what changed. No code exists in the app yet.

When a person on the Field does something towards a Request or Post on the Field, a small impulse travels from the person to that object and fades. The effect lasts about two seconds. It shows that the network is alive, and it must never become irritating.

## 1. Fixed inputs

**Owner decisions**

- On by default, at a calm intensity, with a setting to switch it off.
- Six facts cause an impulse: message, reaction, help offer, admission, forward, status change. All look the same: one muted colour, no arrowheads, no colour by type.
- Impulses are at most 60 s late. The client polls once per 30-60 s while the Field is open.
- Only a visible person to a visible Request or Post. No content is disclosed.
- The viewer's own actions are hidden live and shown in the replay.
- "Replay last 24 h" takes 20-30 s. On a phone its control is in the overflow menu.
- Nothing runs under reduced motion or on a hidden tab. The effect goes quiet while the user pans or arranges.
- Performance is critical: one paint layer, no widget rebuilds, ticker stopped when idle.

**Accepted look:** light variant A and the final dark theme (Appendix A). **Pacing:** Appendix B. **Routes:** Appendix C. Workers do not need files outside the repository.

## 2. Decisions made in this plan

| | Decision | Reason |
|---|---|---|
| D1 | The server returns who, where and a coarse time slot. It does not return the type of event, the recipient of a forward or any row id. | Drawing never uses the type. This limits what the answer says; it does not make guessing impossible (section 3.6). |
| D2 | Each kind of event has its own read rule (section 3.4), and each rule is an existing one, shared and not rewritten. | The endpoint must not show a fact that the Request screen withholds. |
| D3 | Forwards and help offers go only to viewers to whom `BeaconForwardGraphCase` gives every live edge. | The strictest existing rule for forwards. |
| D4 | Admissions go only to viewers who may read the object's involvement. | Strict default until the owner decides otherwise (section 7). |
| D5 | Every actor must pass the member-web rule: symmetric visibility, no block either way. The viewer also counts. | One rule for all six kinds. People who are on the Field only through a private bond or a temporary forward cause no impulse. |
| D6 | The client sends the ids of the objects on its map, and the server checks them again (section 3.3). | An id sent by a client proves nothing. |
| D7 | Muted objects cause no impulse, live or in the replay. The server enforces it. | Mute already means "do not draw my attention here", and a client can hold a stale mute. |
| D8 | A personal archive changes nothing. A closed object counts while it is pinned. | The Field itself ignores `beacon_archived`, and shows closed pinned objects. |
| D9 | The setting is stored on the device, like the other App settings. | No server change. |
| D10 | Activity runs on the ticker of `ConstellationPresenceHaloLayer`. No second ticker. | Epic `tentura-0yej6` makes that layer the single clock for live signals. |
| D11 | No MCP tool. The operation gets an `excluded` row in the coverage manifest. | Section 3.7. |
| D12 | The light glow `#2A9BE0` becomes one named design-system token. All other colours come from existing tokens. | The accepted design needs this one new colour. |

## 3. Server

Paths in this section are under `packages/server/`.

### 3.1 Existing code to extend

| Purpose | Code |
|---|---|
| Batched, authorised read by ids | `lib/data/repository/constellation_field_requests_repository.dart` with its port and case |
| V2 query and id cap | `lib/api/controllers/graphql/query/query_constellation_field_requests.dart`, `_queries_all.dart`, `lib/api/root_router.dart`, `custom_types.dart`, `mappers/constellation_gql_maps.dart` |
| Content access for many ids | SQL `public.beacon_readable_ids(viewer, ids)` |
| Involvement access | SQL `public.beacon_can_read_involvement(beacon, viewer)` |
| Who sees every forward | `isParticipant` in `lib/domain/use_case/beacon_forward_graph_case.dart` |
| Room access | `lib/domain/policy/room_access_policy.dart`; SQL `public.beacon_effective_admission(beacon, viewer)` |
| Actor visibility | the rule in `lib/data/repository/beacon_member_webs_repository.dart`; SQL `public.person_visible_peer_ids_tx(viewer, context)` returns the same symmetric set, once per transaction |
| Blocks for many people | the `blocked` anti-join in `visiblePeers` of `constellation_anchor_projection_reader.dart` |
| Hidden or rejected on the Field | SQL `public.field_item_visible(viewer, kind, id)` |
| Which Posts the Field shows | `_postsAndMemberWebs` in `constellation_field_snapshot_reader.dart` |
| Active mute | the `notification_beacon_mute` test in `room_unread_sql.dart` |
| Per-viewer limit | `lib/domain/policy/fact_search_rate_limiter.dart` |

Attention tables are not a source. They record what the viewer was told, not what happened.

Do not use `fieldPopulationCtesSql`. Its `population` contains bonds, temporary peers and one-way trust, all wider than D5.

### 3.2 Contract

```graphql
constellationActivity(beaconIds: [String!]!, replay: Boolean!): ConstellationActivity!

type ConstellationActivity {
  asOf: String!                 # server clock, ISO 8601 UTC
  events: [ConstellationActivityEvent!]!
}
type ConstellationActivityEvent { personId: String!  beaconId: String!  slot: String! }
```

- There are two fixed windows and no free one. Live: slots of 10 s, those that began in the last 60 s. Replay: slots of 15 min, the last 24 h.
- `slot` is the start of the slot that contains the event, counted from the epoch. The exact time is never sent.
- One row per (person, object, slot). Newest first, at most 1000 rows.
- (person, object, slot) is a stable identity: the same event gives the same row in every poll.
- The viewer comes only from the JWT. The trust context is `kConstellationContext`.
- `beaconIds`: duplicates and blanks are dropped. More than 400 is an `ArgumentError`. An empty list runs no SQL.
- Unknown, unreadable, ineligible and eventless ids all give the same result: no events.
- `events` includes the viewer's own events. The client decides when to show them.
- At most 6 live reads a minute and 10 replays an hour per viewer; one more answers `RateLimitedException`. Every resolver run counts, so GraphQL aliases in one document are counted one by one. Like the existing limiter, the count is kept per server process.

### 3.3 Which objects count

`beacon_readable_ids` decides content access only: it also accepts the viewer's own drafts and objects that the Field hides. An object counts when all of these hold:

1. `published_at` is set and the status is neither draft nor deleted.
2. `field_item_visible` is true (not hidden, not rejected in For you).
3. The viewer has no active mute on it, permanent or timed.
4. For a Post: the same membership, expiry and pin rule as in `_postsAndMemberWebs`. AE02 moves that condition to a shared SQL fragment and uses it in both places.
5. `beacon_readable_ids` returns it, and its author is not blocked in either direction.

The server does not repeat the Field's ranking, its caps or the viewer's filters. Those choose what fits on the map; they grant no access.

### 3.4 Who may see which event

| Event | Source rows | Rule for the viewer | Person shown |
|---|---|---|---|
| Published, status changed | `beacon_activity_event`, types `beaconPublished` and `beaconLifecycleChanged`, `visibility = 0`, `actor_id` not null | none beyond section 3.3 | the actor |
| Admission | latest `beacon_help_offer_admission_event` of the pair (by `seq`), action 0 or 1, and `beacon_participant.room_access = 3` now | may read involvement | the admitted helper, never the person who admitted |
| Help offer | latest `offered` row of the pair in `beacon_commitment_event`; the offer is active now | sees every forward | the helper |
| Forward | `beacon_forward_edge`, `cancelled_at IS NULL` | sees every forward | the sender, never the recipient |
| Message | General `beacon_room_message` (`thread_item_id IS NULL`) with an author, no `system_message_kind`, and not a membership line | room access | the author |
| Reaction | `beacon_room_message_reaction` on such a message, whose author is not blocked | room access | the person who reacted |

**Sees every forward** = `beacon_can_read_involvement` and one of: the author; an end of a live forward edge; a person with a help offer on it, whatever its status; **for a Post only**, an admitted member. A Request steward or an admitted Request participant without an offer does not qualify. A Post steward who is not a member does not qualify either: the graph gives them only part of the tree. AE01 moves this rule to one place that the graph case and activity both use.

**Room access** = `beacon_effective_admission` and one of: the author, a `beacon_steward` row, `room_access = 3`. The extra condition matters: the SQL function also accepts a participant row with `role = 1` alone, which `RoomAccessPolicy` does not. Today steward promotion writes both rows and nothing deletes the steward row, but no database rule keeps them equal.

**Active offer** = `beacon_help_offer.status = 0` and no coordination row with `response_type = 4`. Decline, removal and release all set the status to 1, and a new offer deletes the old coordination row. Admission history is not consulted, so an old decline cannot hide a new offer. A readmitted helper's old offer keeps its old time and causes no new impulse; the readmission itself does.

**Never returned:** declined, withdrawn, removed or released offers; cancelled forwards; events of a person outside D5 or of a deleted account; anything from Questions or item threads; system lines; drafts. A forward that its recipient rejected is still returned, because its disappearance would reveal the rejection.

### 3.5 Bounded work

One statement is not enough: the work inside it must be bounded too.

```
eligible     section 3.3 without the readability check, for the given ids
facts        per source: scan by beacon id and time, then
             DISTINCT (kind group, beacon, person, slot)    <- before any function call
readable     beacon_readable_ids($viewer, ids that have facts)
involved     beacon_can_read_involvement, only for ids with admission, offer or forward facts
full_chain   the AE01 rule, only for ids with offer or forward facts
in_room      the room rule, only for ids with message or reaction facts
actors       DISTINCT persons of allowed facts, joined to unnest(person_visible_peer_ids_tx) ∪ viewer,
             anti-joined to the viewer's blocks
result       DISTINCT (person, beacon, slot) ORDER BY slot DESC LIMIT 1000
```

- Expensive functions run per object with facts, never per event. Call-count tests prove it (AE03 to AE05).
- With no facts, no access function and no visibility function runs. With facts, the symmetric set is computed at most once: `beacon_readable_ids` and the actor filter share the memo of the transaction.
- `block_hides` is symmetric and is not called per person. Use the anti-join.
- `beacon.last_activity_at` may skip objects for messages, reactions and forwards only. The other three sources do not bump it.
- `beacon_commitment_event` and `beacon_help_offer_admission_event` are indexed by beacon and person, not by time. Read the latest row per pair for the given beacons, then test its time.

**Reactions** carry no beacon id and have no index on time. AE05 adds an index on `created_at`. A 24 h read then still looks at all reactions of that day, in every Request. Checkpoint P measures this before the endpoint exists.

**Checkpoint P (manager, between AE05 and AE06, not a bead).** Run the read on the local performance databases with 400 ids, hot and cold, live and replay, `EXPLAIN (ANALYZE, BUFFERS)`. Limits at the 95th percentile, hot: quiet live read 10 ms, busy live read 50 ms, replay 150 ms; no sequential scan of messages, reactions or activity events. If only reactions break the limit, insert one bead before AE06 that adds `beacon_id` to the reaction table with an index on (`beacon_id`, `created_at`). AE06 does not start before the result is recorded in this file.

**Result of checkpoint P, 2026-12-28: the limits are broken.** Copy of a performance database at migration 0435 with a deliberately heavy synthetic load: 400 ids of 500 messages each, 424 000 messages, 300 000 reactions, 108 000 activity events, about 1000 visible people from the stored visible set, so without MeritRank time. p95 in ms, hot: quiet live read 518 (limit 10), busy live read 583 (50), replay 1041 (150). First read of a session: 444, 516 and 960; the disk cache was not dropped. No sequential scan of messages, reactions or activity events, but the reactions source walks every message of the 400 objects and does not use the index on `created_at`. The read is therefore off by default (`FIELD_ACTIVITY_ENABLED`) and its Settings row is hidden (`kFieldActivityEnabled`) until `tentura-b35w4.24` is done.

### 3.6 What the answer still tells

Leaving out the type does not prevent inference. A viewer who reads the endpoint repeatedly can notice that a row appeared or vanished, and an impulse to a silent Request narrows down what happened. The plan accepts this for the following reasons and limits:

- Each viewer group already reads the underlying fact, with a more exact time, in the app: forwards and offer states in the forward graph, messages in the room, members in the People list.
- Slots, fixed windows and the read limit make the endpoint worse than the app as a monitoring tool.

| Change between two reads | What the viewer sees | Already visible to them in |
|---|---|---|
| offer declined, withdrawn, removed | the offer row is gone | forward graph (`offerStatus`) |
| forward cancelled | the row is gone | forward graph |
| forward rejected by its recipient | no change | - (private) |
| block, either way | rows of that person are gone | everywhere |
| viewer loses room or involvement access | those rows are gone | the Request screen |

### 3.7 MCP coverage

The coverage test requires a row for every client GraphQL operation. AE07 adds this one to `docs/plans/mcp-coverage.json`:

| Field | Value |
|---|---|
| `id`, `operation` | `gql.ConstellationActivityFetch`, `ConstellationActivityFetch` |
| `surface`, `transport`, `authorization` | as in the row `gql.ConstellationMutualTrustFetch`, without the MCP part |
| `uiEntry` | the activity repository file |
| `liveHandler` | `packages/server/lib/api/controllers/graphql/query/query_constellation_activity.dart#QueryConstellationActivity.constellationActivity` |
| `inputSchema`, `outputSchema` | variables and selection set of the `.graphql` file |
| `tools`, `visibleUnder` | `[]`, `[]` |
| `status`, `exclusion` | `excluded`, `internal/dev` |
| `exclusionReason` | "Timing feed for a decorative Field animation. Polled by an agent it becomes a per-person activity log; the underlying facts stay available through the per-Request tools." |
| `testPath` | the GraphQL Postgres test of AE06 |

No other allowed category fits better, and `gql.GraphFetch` and `gql.RatingFetch` already use `internal/dev` for a disclosure reason. The row and recomputed totals also go to `docs/plans/mcp-coverage.md`. `docs/plans/statement-search/baselines.json` freezes the SHA-256 of the JSON file; update that digest only, and leave the migration snapshot beside it alone. No tool schema changes.

## 4. Client

Paths in this section are under `packages/client/lib/`, and under `features/constellation/` when they start with `ui/`, `domain/` or `data/`.

### 4.1 Data flow

```
ConstellationActivityPort -> ConstellationActivityCase -> ConstellationActivitySession
   (V2 read)                  (stamps elapsed time)        (generation, polling, replay)
                                                                 |
                                live / replay planner (pure Dart)
                                                                 |
                              ConstellationActivityTimeline
                 repaint signal |                | next-deadline signal
                                v                v
                       ConstellationPresenceHaloLayer (one ticker, one wake-up)
```

A small cubit exposes only the mode to widgets: off, live, replay loading, replay running, message. Impulses never go through cubit state, because each emission would rebuild widgets.

### 4.2 Existing code to extend

| Need | Reuse |
|---|---|
| Read, case, mock | `domain/port/constellation_mutual_trust_port.dart`, `data/repository/constellation_mutual_trust_repository.dart` and `_mock.dart`, `domain/use_case/constellation_mutual_trust_case.dart` |
| V2 routing | `_tenturaDirectOperationNames` in `data/service/remote_api_client/build_client.dart` (top-level `lib/data`) |
| Transport-level tests | `test/data/service/remote_api_client/retry_later_wire_support.dart` |
| Timers | `WakeUpPort`, `test/support/fake_wake_up_port.dart` |
| Tab, app and screen visibility | `ConstellationFieldStoreCase`: `setVisible`, leases, `visibilityChanges` (AE08 connects the missing part) |
| Ticker | `_pulse` and `_syncTicker` in `ui/widget/constellation_presence_halo_layer.dart` |
| Bodies and name plates on screen | `ConstellationPresentationFrame.bodies`, `.labels` |
| Edges that are drawn now | `edgeKindByPair` in `ui/scene/constellation_scene_controller.dart` |
| Halo and selection-ring sizes | `constellationPresenceHaloGeometry`, `constellationNodeRingGeometry` |
| Unread pulse start | the `added` ids in `ConstellationFieldUnreadGlowLayer.didUpdateWidget` |
| Overflow menu | `_ConstellationOverflowAction` in `ui/widget/constellation_app_bar.dart`, shared by both bars |
| Replay strip | `ui/widget/constellation_forward_tree_overlay_bar.dart` and its slot in `constellation_body.dart` |
| Default-on setting | `getIsIntroEnabled` in `features/settings/data/repository/settings_repository.dart`; `_readDeviceFlag` defaults to off and does not fit |
| Settings row | `TenturaMenuTile` with a `Switch`, as in `noisy_wall_tile.dart` |

The paint slot is in `ui/widget/constellation_viewport_overlay.dart`, directly after the presence halos and before the new-person ring. The only new widget is the replay strip.

### 4.3 Time

- The wall clock of the device is never used. `ClockPort.now()` can jump and can be wrong.
- AE07 adds a small monotonic port, `ElapsedClockPort` (`Duration get elapsed`, a `Stopwatch` in production), beside `ClockPort`.
- Each response keeps `asOf` and `slot` as UTC instants, and the elapsed time at which the request was **sent**. Server time now = `asOf` + elapsed since sending. This can only run ahead of the true server time, so an impulse is never later than calculated.
- An impulse starts at slot + 50 s plus a fixed offset of 0-5 s derived from its identity. If that moment has passed, it starts as soon as pacing allows. It never starts later than slot + 60 s; then it is dropped. An event is never older than its slot, so no impulse is more than 60 s late.
- Poll every 40 s. The latest useful answer for an event arrives 40 s plus the response time after the event, which leaves up to 10 s for a slow response.

### 4.4 Session: one generation-based state machine

Polling needs all of: account ready, Field screen visible, browser tab or app visible, tickers enabled, map mode, setting on, no reduced motion. The session reads the current values when it is created; the visibility stream reports changes only.

| Trigger | Effect |
|---|---|
| any condition becomes false, account change, mode change | new generation: timers cancelled, planned and active impulses removed, answers of older generations ignored |
| all conditions true again | one read at once, then every 40 s. A start that was due before this moment is dropped; one due later plays normally |
| replay tapped | new generation: an unfinished live read is ignored, live polling pauses, one replay read |
| replay ends, stops, fails or is empty | new generation; live polling starts afresh if its conditions hold |
| **quiet** begins | active impulses fade within 0.18 s; starts due during quiet are dropped, never caught up. A replay stops for good |
| the Field data, a mute, a block or a hide changes | pairs that are no longer allowed are removed at once, planned and active |

**Quiet** holds during: pan, zoom, node drag, layout transition, Arranging, composer, tag view, forward-tree overlay, or an open sheet, dialog or focused text field. During the fade the impulse keeps its route and moves with the map.

**Before each start** the pair is checked again against the current map. It is skipped if either end is off the map, off screen, in a collapsed cluster or dimmed, if the object is muted, or, in live mode, if the person is the viewer.

Requests never overlap. A failed or rate-limited live read shows nothing and waits for the next poll.

### 4.5 One ticker, one wake-up

After `tentura-0yej6.3` the halo layer has one controller for halos and the pending-offer link and can run with nobody online. Activity adds a reason to run it and one timer.

- The timeline has two signals. **Repaint** fires when something visible changed. **Next deadline** changes whenever a start is added, removed or moved. An idle layer must hear about a new start although nothing visible changed and no widget is rebuilt.
- The layer owns exactly one `WakeUpPort` handle for the next deadline. It replaces the handle on every change of that signal and cancels it on disposal, on reduced motion and when `TickerMode` is off.
- `run = !reduceMotion && (halo on screen || pending link on screen || timeline.isAnimating)`. On a tick the layer passes `ElapsedClockPort.elapsed` to the timeline; the controller's own value goes back and forth and cannot measure time.
- Activity is a second `CustomPaint` in its own `RepaintBoundary`. It repaints on the timeline only.
- The replay strip advances and the replay ends through `WakeUpPort` in the session, not through frames, so a long gap without impulses cannot stall it.

### 4.6 Drawing rules

- If an edge between the pair is drawn now (either direction), the impulse follows it and never bends it. Attachment edges are drawn only around a selection, so most routes are free curves.
- The outline follows the object's real shape. `tentura-0yej6.7` changes Requests to larger rounded squares and Posts to speech bubbles; AE16 takes the outline from that shape code.
- Selected object: the impulse ends at the selection ring, and the outline is outside it at 60 %.
- Unread pulse first: no outline. Unread pulse during an outline: the outline leaves within 0.18 s.
- Several arrivals at one object draw one outline with the maximum strength at each angle.

### 4.7 Accessibility

The effect is decoration and has no semantics. The replay strip is a normal control with labels. Under reduced motion the menu item is disabled with a short explanation, and the setting stays available.

## 5. Dependencies outside this epic

| Bead | Why | Needed by |
|---|---|---|
| `tentura-0yej6.3` | the halo layer is the single ticker and works with nobody online | AE15 |
| `tentura-0yej6.2` | pending-offer edge in `edgeKindByPair`; `viewerMuted` on the client | AE16, AE19 |
| `tentura-0yej6.7` | new Request and Post shapes and sizes | AE16 |

All three wait on `tentura-99ugy.42`. **Do not dispatch AE15 or later until they have landed and the manager has compared AE15, AE16 and AE19 with the code that really landed.** `tentura-0yej6.3` puts its pending-link tests in files named in its own test command; if it creates another file, add it to AE15's command.

`tentura-0yej6.5` (24 h active glow) is independent.

## 6. Beads

Suggested epic title: "Field activity edges". One lane, order AE01 to AE22. Every row of "Depends on" is a real dependency and must be entered as one; the order alone is not enough.

Conventions for every bead:

- Test paths are relative to the package. Files marked **new** are created by the bead.
- Recipe: `tdd-loop-complex-no-context` for complex, `tdd-loop-medium-no-context` for medium. No bead is `simple`.
- Extend the code named in the brief. A parallel widget, ticker, timer or access predicate is a defect.
- The first test file in the command is the primary one: it must fail without the change.
- Do not bump the client version. No golden or pixel tests, also none that render to an image in memory. No timing, performance or browser tests.
- New text goes to both ARB files with the same keys and placeholder metadata.
- **Evidence rule exception to grant when the beads are created:** AE09 to AE14 are pure components that no screen uses yet. Their real-path proof is AE19 (live) and AE21 (replay), which drive the shared transport fixture of AE07 through repository, session and widget.

| Bead | Title | Complexity | Depends on |
|---|---|---|---|
| AE01 | Server: one shared rule for "sees every forward" and one for room access | complex | - |
| AE02 | Server: which objects count for activity | complex | - |
| AE03 | Server: activity read with publications, status changes and admissions | complex | AE02 |
| AE04 | Server: add help offers and forwards | complex | AE01, AE03 |
| AE05 | Server: add messages and reactions | complex | AE01, AE03 |
| P | Checkpoint: query plans (manager) | - | AE04, AE05 |
| AE06 | Server: `constellationActivity` query with fixed windows and limits | medium | P |
| AE07 | Client: activity read, server time and transport fixture | medium | AE06 |
| AE08 | Hidden browser tab and backgrounded app reach the Field store | medium | - |
| AE09 | Live planner | medium | AE07 |
| AE10 | Replay planner | medium | AE09 |
| AE11 | Impulse routes and contact points | complex | - |
| AE12 | Impulse timeline with a deadline signal | complex | AE09, AE11 |
| AE13 | Colour token and look for both themes | medium | - |
| AE14 | Mesh and painter | complex | AE12, AE13 |
| AE15 | Activity on the halo layer's ticker | complex | AE14, 0yej6.3 |
| AE16 | Connect activity to the map | complex | AE15, 0yej6.2, 0yej6.7 |
| AE17 | Live session: polling and cancellation | complex | AE08, AE09, AE12 |
| AE18 | Setting "Show activity on the Field", on by default | medium | - |
| AE19 | Live activity on the Field screen | complex | AE16, AE17, AE18 |
| AE20 | Replay session | complex | AE10, AE19 |
| AE21 | Replay controls | medium | AE20 |
| AE22 | Legend and Field documentation | medium | AE21 |

AE18 to AE21 go to users in one push. The switch must not appear before live activity works.

---

### AE01 Server: one shared rule for "sees every forward" and one for room access

**Complexity:** complex. **Depends on:** none.

**Description.** Give two existing access rules a form that works for many ids, and keep one definition of each.

1. Move the `isParticipant` rule of `BeaconForwardGraphCase` into a set-wise SQL fragment and a port method on the forward-edge repository: viewer and ids in, the ids whose every live edge the viewer may see out. It includes `beacon_can_read_involvement`. The graph case calls the method instead of its own expression.
2. Add a set-wise room-access method that is no wider than `RoomAccessPolicy.canUseRoom`: `beacon_effective_admission` and (author, steward row or `room_access = 3`).

Behaviour of the forward graph must not change. Test doubles that implement the two ports by hand must still compile; the command runs the two suites that hold them.

**Acceptance criteria**

1. A Postgres table test runs `BeaconForwardGraphCase` and the new method for the same viewer and object. Every fixture has one live branch unrelated to the viewer, and the method returns the id exactly when the graph returns that branch. Viewers: author; sender; recipient; recipient of a cancelled forward; active, withdrawn and declined offerer; a declined offerer who can read content only through the hierarchy; admitted Request participant without an offer; Request steward without an offer; admitted Post member; Post steward who is not a member; stranger with content access; stranger with involvement access.
2. A viewer without involvement access is never returned, whatever old offer row they have.
3. A second table test compares the room method with `RoomAccessPolicy.canUseRoom` over the real repository: author, steward, admitted participant, removed participant, participant with `role = 1` but no steward row and no access, addressee of a converted Post, viewer blocked by the author of a Post. The method never returns an id that the policy refuses.
4. Both methods use one statement for 1 id and for 50 ids.
5. The existing graph-case tests pass; only their set-up for the new port method changes.

**Files.** New: `lib/data/repository/forward_full_chain_sql.dart`, `lib/data/repository/room_access_sql.dart`. Changed: forward-edge and beacon-room ports and repositories, `lib/domain/use_case/beacon_forward_graph_case.dart`.

```
alloy_test_cmd: scripts/run_tests.sh server-files test/data/repository/activity_access_rules_pg_test.dart test/domain/use_case/beacon_forward_graph_case_test.dart test/domain/policy/room_access_policy_test.dart test/domain/use_case/user_bookkeeping_case_test.dart test/domain/use_case/user_block_case_test.dart
```

New test: `activity_access_rules_pg_test.dart`.

---

### AE02 Server: which objects count for activity

**Complexity:** complex. **Depends on:** none.

**Description.** Add a SQL fragment that reduces a list of ids to the objects of section 3.3, points 1 to 4, and a repository method that also applies point 5 for tests and later use. Extract the Post condition (membership, expiry, pin) from `_postsAndMemberWebs` and the mute test from `room_unread_sql.dart` into shared fragments, and use them in the old places too. The Field snapshot must return the same rows as before.

**Acceptance criteria**

1. A table test passes ids of every kind in one call and gets back only the eligible ones. Eligible: an open Request; the viewer's own Request; a closed Request pinned by the viewer; an open Post of the viewer; an open Post where the viewer is an admitted addressee; an expired or closed Post pinned by the viewer; an object in the viewer's personal archive.
2. Not eligible: the viewer's own draft; a deleted object; an object hidden on the Field; a Request rejected in For you; a Post where the viewer is not a member; an expired Post that is not pinned; an object with a permanent mute or with a timed mute still running; an object whose author is blocked, in each direction; an unreadable object; an unknown id.
3. A timed mute that has ended does not exclude the object.
4. The Field snapshot and unread tests named below pass unchanged.
5. One statement for 1 id and for 400 ids.

**Files.** New: `lib/data/repository/field_activity_eligibility_sql.dart`. Changed: `constellation_field_snapshot_reader.dart`, `room_unread_sql.dart`.

```
alloy_test_cmd: scripts/run_tests.sh server-files test/data/repository/field_activity_eligibility_pg_test.dart test/data/repository/constellation_field_unread_pg_test.dart test/data/repository/constellation_field_requests_repository_pg_test.dart
```

New test: `field_activity_eligibility_pg_test.dart`.

---

### AE03 Server: activity read with publications, status changes and admissions

**Complexity:** complex. **Depends on:** AE02.

**Description.** Add `ConstellationActivityPort` (viewer, context, ids, replay or live) and its Postgres repository: section 3.5 with the first two rows of section 3.4. Slots and windows are those of section 3.2. Actors follow D5: `person_visible_peer_ids_tx` plus the viewer, minus blocks, deleted accounts excluded. Leave the source list easy to extend. Register repository and mock.

**Acceptance criteria**

1. One call returns the actor of a publication, the actor of a status change and an admitted helper, each with the correct object and slot start. The admitting person is not returned.
2. An admission is returned to a viewer with involvement access and not to a viewer with content access only.
3. No row for: a null `actor_id`; an event with `visibility = 1`; an admission followed by a decline or removal, also when both have the same `created_at` (the later `seq` counts); a helper whose `room_access` is no longer 3.
4. No row for an actor who is known only through a bond, only through a temporary forward, or only by one-way trust; none after a block in either direction; none for a deleted account. The viewer's own event is returned.
5. An object that AE02 rejects gives no row even when it has events.
6. Live: events 09:59:59.9 and 10:00:00.1 give two slots; two events in one 10 s slot give one row; the event of a slot that began more than 60 s ago gives none. Replay: slots of 15 minutes, nothing older than 24 h. Filtering happens before slots are merged: a blocked and a visible actor in the same slot give the visible one.
7. Counting stubs for `person_visible_peers_symmetric` and `beacon_can_read_involvement`: no facts give 0 calls of both; 400 objects without admissions give 0 involvement calls; 50 events of one person on one object give at most 1 call of each; facts on unreadable objects only give at most 1 visibility call.
8. One statement for 1 id and for 400 ids; none for an empty list.

**Files.** New: port, entity, repository, mock. Changed: `lib/consts/constellation_consts.dart`, `test/support/test_dependency_graph_expectations.dart`.

**Test patterns.** `constellation_mutual_trust_repository_pg_test.dart` (visibility stub), `test/api/controllers/websocket/presence_watch_query_count_pg_test.dart` (statement count).

```
alloy_test_cmd: scripts/run_tests.sh server-files test/data/repository/constellation_activity_repository_pg_test.dart test/app/test_dependency_graph_pg_test.dart
```

New test: `constellation_activity_repository_pg_test.dart`.

---

### AE04 Server: add help offers and forwards

**Complexity:** complex. **Depends on:** AE01, AE03.

**Description.** Add the two sources to the AE03 statement, for viewers that the AE01 forward rule returns. Offer eligibility and time follow "Active offer" in section 3.4.

**Acceptance criteria**

1. A forward and an offer are returned to every viewer role that AE01 accepts, and to none that it refuses, including a reader with involvement access who is not part of the chain.
2. A forward returns its sender. The recipient's id is in no row.
3. A cancelled forward gives no row. A forward rejected by its recipient gives the same row as before the rejection.
4. These sequences go through the real use cases or repositories. No offer row after: offer then decline; offer then withdrawal; offer then removal; offer then release. A row at the time of the second offer after: decline then new offer; withdrawal then new offer. After removal then readmission: an admission row and no new offer row.
5. A coordination row with `response_type = 4` left over from old data hides an active offer from everyone, the author included.
6. Editing an active offer gives no new row.
7. A blocked or invisible offerer or sender gives no row.
8. Successive reads across cancellation, decline, rejection and block give exactly the changes in the table of section 3.6.
9. The statement count stays one. The full-chain rule runs only for objects with offer or forward facts, proven with a counting stub.

**Files.** Changed: `lib/data/repository/constellation_activity_repository.dart`.

```
alloy_test_cmd: scripts/run_tests.sh server-files test/data/repository/constellation_activity_offers_forwards_pg_test.dart test/data/repository/constellation_activity_repository_pg_test.dart
```

New test: `constellation_activity_offers_forwards_pg_test.dart`.

---

### AE05 Server: add messages and reactions

**Complexity:** complex. **Depends on:** AE01, AE03.

**Description.** Add General messages and reactions on them, for viewers that the AE01 room rule returns. Add a migration with the next free number: an index on `beacon_room_message_reaction (created_at)`. It changes no column, so Hasura metadata stays as it is.

**Acceptance criteria**

1. The author, a steward and an admitted member get the message author and the person who reacted. A content reader gets neither. A removed member and a participant with only `role = 1` get neither.
2. No row for a Questions or item-thread message, a system message, a membership line, or a reaction on any of them.
3. A new reaction on a message older than 24 h is returned in the slot of the reaction.
4. A blocked author's message gives no row. A visible person's reaction on a blocked person's message gives no row. A blocked person's reaction on a visible person's message gives no row.
5. A member of a Post gets its General messages; a viewer who left the Post does not.
6. The statement count stays one. The room rule runs only for objects with message or reaction facts, and 100 messages in one object cause one call.
7. The migration test upgrades a database from the previous migration and finds the index.

**Files.** Changed: `lib/data/repository/constellation_activity_repository.dart`, `lib/data/database/migration/_migrations.dart`. New: one migration file.

```
alloy_test_cmd: scripts/run_tests.sh server-files test/data/repository/constellation_activity_discussion_pg_test.dart test/data/repository/constellation_activity_repository_pg_test.dart
```

New test: `constellation_activity_discussion_pg_test.dart`.

---

### AE06 Server: `constellationActivity` query with fixed windows and limits

**Complexity:** medium. **Depends on:** checkpoint P.

**Description.** Add `ConstellationActivityCase` and the V2 query of section 3.2. Give `FactSearchRateLimiter` a neutral name and use it for both callers. Two budgets per viewer: 6 live reads a minute, 10 replays an hour. The budget is taken once per resolver run, before the port is called.

**Acceptance criteria**

1. A call without credentials is rejected before the port is called. The viewer is the JWT subject.
2. 401 distinct ids give `ArgumentError`, 400 pass. Duplicates and blanks do not reach the port. An empty list takes no budget and does not reach the port.
3. The seventh live read within a minute and the eleventh replay within an hour give `RateLimitedException`; the port is not called. The budgets are separate, and another viewer is not affected.
4. One document with 10 aliases of the field reaches the port 6 times.
5. A Postgres test sends the document through the real schema with a real JWT and gets `asOf` and one event. The same call with ids of a muted, a hidden, a draft and an unreadable object gives no events and no error.
6. A schema test asserts the exact field and argument lists: no type, no exact time, no free window.
7. The saved-fact search tests pass with the renamed limiter.

**Files.** New: `lib/domain/use_case/constellation_activity_case.dart`, `lib/api/controllers/graphql/query/query_constellation_activity.dart`. Changed: `lib/domain/policy/fact_search_rate_limiter.dart` (rename), `saved_fact_case.dart`, `_queries_all.dart`, `custom_types.dart`, `mappers/constellation_gql_maps.dart`, `lib/api/root_router.dart`, `test/support/test_dependency_graph_expectations.dart`.

```
alloy_test_cmd: scripts/run_tests.sh server-files test/api/controllers/graphql/constellation_activity_graphql_pg_test.dart test/api/controllers/graphql/query_constellation_activity_test.dart test/domain/use_case/saved_fact_search_case_test.dart test/app/test_dependency_graph_pg_test.dart
```

New tests: the two GraphQL files.

---

### AE07 Client: activity read, server time and transport fixture

**Complexity:** medium. **Depends on:** AE06.

**Description.** Add the schema fields, the `ConstellationActivityFetch` operation, port, repository, mock, `ConstellationActivityCase` and `ElapsedClockPort` (section 4.3). The result keeps `asOf`, each `slot` and the elapsed time at sending. Route the operation to V2. Do not cache it. Add a shared fixture on top of `retry_later_wire_support.dart` that answers this operation with given JSON; AE19 and AE21 use it. Add the MCP row, totals and digest of section 3.7.

**Acceptance criteria**

1. A JSON answer through the real `RemoteApiService` gives a result with the exact UTC instants and the elapsed time at sending. A device wall clock that is wrong by one day changes nothing.
2. Server time now, asked 5 s after a request that took 8 s, is `asOf` + 13 s.
3. An event with an unreadable time or a missing id is skipped and the others are kept.
4. A transport error and a rate-limit answer reach the caller as errors. The next call sends a new request.
5. An empty id list sends nothing.
6. `isTenturaDirectOperation('ConstellationActivityFetch')` is true.
7. A test for this row asserts every field of the table in section 3.7, and the coverage and statement inventory tests pass.

**Files.** New: port, entity, repository, mock, case, `.graphql` file, `ElapsedClockPort` with service and `test/support/fake_elapsed_clock_port.dart`, wire fixture. Changed: `lib/data/gql/schema.graphql`, `build_client.dart`, `test/architecture/use_case_constructor_dependencies_test.dart`, `packages/server/test/agent/mcp/mcp_coverage_inventory_test.dart`, `docs/plans/mcp-coverage.json`, `docs/plans/mcp-coverage.md`, `docs/plans/statement-search/baselines.json`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/data/service/remote_api_client/constellation_activity_wire_test.dart test/data/service/remote_api_client/direct_operation_routing_test.dart test/architecture/use_case_constructor_dependencies_test.dart test/architecture/use_case_dependency_wiring_test.dart && scripts/run_tests.sh server-files test/agent/mcp/mcp_coverage_inventory_test.dart test/statement_search/a01_inventory_test.dart
```

New test: `constellation_activity_wire_test.dart`.

---

### AE08 Hidden browser tab and backgrounded app reach the Field store

**Complexity:** medium. **Depends on:** none.

**Description.** `ConstellationFieldStoreCase.setVisible` is the browser-tab input of the store, but no production code calls it, so a hidden tab counts as visible. Call it from the Field's existing `WidgetsBindingObserver`: `hidden`, `paused` and `detached` mean hidden, `resumed` and `inactive` mean visible. Apply the current `WidgetsBinding.instance.lifecycleState` when the Field opens. Add a synchronous getter for the combined visibility, because the stream reports changes only. This also makes the store stop fetching on a hidden tab, as `docs/features/constellation.md` already says.

**Acceptance criteria**

1. A widget test sends lifecycle states through the test binding, not through the setter. After `hidden`, the store reports not visible and sends no lazy refresh; after `resumed` it catches up once.
2. A Field opened while the app is hidden starts as not visible.
3. With two leases, one of them visible, a hidden tab still means not visible.
4. `inactive` alone (a desktop window without focus) changes nothing.
5. The screen test for Home tabs and covering routes passes unchanged.
6. The existing cancellation of a drag on `hidden` still works.

**Files.** Changed: `ui/widget/constellation_body.dart` or `ui/screen/constellation_screen.dart`, `ui/bloc/constellation_cubit.dart`, `domain/use_case/constellation_field_store_case.dart`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/constellation_tab_visibility_test.dart test/features/constellation/constellation_field_store_case_test.dart test/features/constellation/constellation_screen_presence_test.dart test/features/constellation/constellation_drag_release_paths_test.dart
```

New test: `constellation_tab_visibility_test.dart`. The real browser check is in section 8.

---

### AE09 Live planner

**Complexity:** medium. **Depends on:** AE07.

**Description.** Add a pure Dart planner under `domain/activity/`: results of AE07 in, planned starts on the elapsed clock out. Timing follows section 4.3 and limits follow Appendix B. It keeps the starts of the last minute and the identities it has seen, so a new poll cannot break a limit or repeat an event. No timers, no Flutter imports.

**Acceptance criteria**

1. An identity in two overlapping polls is planned once.
2. No start is later than slot + 60 s, for response times of 0, 5 and 12 s. A start that cannot meet this is dropped.
3. A device wall-clock change between two polls does not move any start.
4. Two events in one slot start at different, repeatable moments.
5. A generated busy hour (fixed seed), polled every 40 s: at most 6 starts in any 60 s, 2.5 s between any two, 60 s for one pair, 6 s for one object, at most 2 at once.
6. 50 slots of one pair within a minute give one start.
7. Events of the viewer are dropped.
8. `dropDueBefore` removes earlier starts and keeps later ones; `removePairs` removes the given pairs.
9. Memory is bounded: after 24 h of polls the planner holds identities of the last two minutes only.

**Files.** New: `domain/activity/constellation_activity_pacing.dart`, `constellation_activity_live_planner.dart`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/domain/constellation_activity_live_planner_test.dart
```

New test.

---

### AE10 Replay planner

**Complexity:** medium. **Depends on:** AE09.

**Description.** Add a pure planner that places one replay answer on 25 s. 34 % of the mapping follows clock time and 66 % the order of events, so quiet nights are short. The mapping also gives the server time for a replay position. Reuse the pacing rules of AE09 with the replay numbers of Appendix B.

**Acceptance criteria**

1. For a generated day (fixed seed) every impulse ends within 25 s, with at most 90 starts, at most 6 at once and 2.2 s between starts of one pair.
2. The clock never goes back, begins 24 h before `asOf` and ends at `asOf`. A replay across midnight gives the correct date and time in UTC.
3. The viewer's own events are included.
4. An empty answer gives an empty plan. One event, and 200 events in one slot, do not throw.
5. The same answer gives the same plan twice.

**Files.** New: `domain/activity/constellation_activity_replay_planner.dart`. Changed: `constellation_activity_pacing.dart`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/domain/constellation_activity_replay_planner_test.dart
```

New test.

---

### AE11 Impulse routes and contact points

**Complexity:** complex. **Depends on:** none.

**Description.** Add a pure geometry file. Input: source body, target shape, other bodies, name plates, whether an edge of the pair is drawn, whether the target is selected, whether the source has an online halo. Output: a sampled path with cumulative length, departure and arrival points, the target outline by angle, and the lit centre of the outline. Follow Appendix C exactly. The target shape is an interface with a circle and a rounded rectangle; AE16 adds the Field's shapes. No painting.

**Acceptance criteria**

1. With no obstacle the route is the default of Appendix C: side +0.5, control point in the middle.
2. With a drawn edge the route is the straight line, even under a plate or through a body.
3. With a plate only on the default side, the route has no sample under that plate.
4. With a body on every open side and a plate on another, the route passes under the plate and through no body.
5. On 200 generated layouts (fixed seed) with centres at least 50 px apart, every sample is finite and the path is at most 1.4 times the distance of the centres.
6. The path starts 3 px outside the source body, or outside its halo when online. It ends 3 px outside the target, or outside the selection ring when selected.
7. When the arrival point is under the target's plate, the lit centre is the nearest free angle in 5 degree steps plus 10 degrees. Otherwise it is the arrival angle.
8. The outline of a circle and of a rounded rectangle at 0, 45, 90 and 180 degrees is exact within 0.5 px.
9. Translating a route moves every sample by the offset and does not score again.
10. Bodies that touch or coincide give no route and no exception.

**Files.** New: `ui/util/constellation_activity_geometry.dart`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/ui/util/constellation_activity_geometry_test.dart
```

New test.

---

### AE12 Impulse timeline with a deadline signal

**Complexity:** complex. **Depends on:** AE09, AE11.

**Description.** Add `ConstellationActivityTimeline`: planned starts and a frame's elapsed time in, active impulses with their phases (Appendix A) out. It owns no ticker, timer or clock. It has the two signals of section 4.5: repaint, and next deadline as a `ValueListenable<Duration?>`. A callback resolves each start to a route or rejects it. It handles quiet, unread pulses, translation and removal of pairs.

**Acceptance criteria**

1. Adding a start to an idle timeline changes the deadline signal and sends no repaint. Adding an earlier start changes the deadline to it. Removing the last start sets it to null.
2. Travel takes 0.75 s for 100 px and 1.10 s for 2000 px; both impulses are gone 1.66 to 2.01 s after their start.
3. After the last impulse `isAnimating` is false and further ticks send no repaint.
4. `setQuiet(true)` brings all strengths to zero within 0.18 s. Starts due while quiet are dropped; a start due after `setQuiet(false)` plays.
5. A start found more than 1.5 s late is skipped.
6. If the unread pulse began before arrival, the outline strength stays zero. If it begins during the outline, the strength is zero 0.18 s later.
7. Three arrivals at one object give one outline with the maximum at each angle.
8. `removePairs` removes planned and active impulses of a pair at once, without a fade, and sends one repaint.
9. `translate` moves active routes and keeps their phase.
10. Two starts that the resolver rejects cause no repaint and leave the next deadline correct.

**Files.** New: `ui/util/constellation_activity_timeline.dart`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/ui/util/constellation_activity_timeline_test.dart
```

New test.

---

### AE13 Colour token and look for both themes

**Complexity:** medium. **Depends on:** none.

**Description.** Add the light glow `#2A9BE0` as a named palette value and expose the activity glow through `TenturaFieldColors`. Add a look object with the numbers of Appendix A for light and dark. All other colours are computed from existing tokens.

**Acceptance criteria**

1. The light field colours give `#2A9BE0`; `copyWith` and `lerp` include the new field.
2. The light look gives `onBrandContainer` for the point, `bg` for the rim and the midpoint of `brand` and `onBrandContainer` for the fibre. The dark look gives `bg` for the rim and the midpoint of `graphEdgePath` and `brand` for the ink.
3. Strength and width as functions of distance and wake match Appendix A at five listed points per theme.
4. The palette tests and the raw-colour checks pass.

**Files.** New: `ui/widget/constellation_activity_look.dart`. Changed: `lib/design_system/tentura_colors.dart`, `tentura_field_colors.dart`, `docs/tentura-design-system.md`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/ui/widget/constellation_activity_look_test.dart test/design_system/tentura_field_colors_test.dart test/design_system/tentura_color_palette_test.dart
```

New test: `constellation_activity_look_test.dart`.

---

### AE14 Mesh and painter

**Complexity:** complex. **Depends on:** AE12, AE13.

**Description.** Add a mesh builder that writes all impulses into one vertex buffer, and a `CustomPainter` that repaints on the timeline. Light uses one `drawVertices` call. Dark draws the rim first in normal blending, then the light in `BlendMode.plus`. Reuse buffers between frames. Tests read the vertex data and a recording canvas, never pixels.

**Acceptance criteria**

1. One `drawVertices` call in light and two in dark, with one impulse and with six. The blend modes are `srcOver`, and `srcOver` then `plus`.
2. At mid-travel the vertices with the point's colour and alpha lie within the point's radius plus its soft edge around the head.
3. No fibre vertex lies ahead of the point. Glow vertices may, and end where Appendix A says.
4. All vertices of one impulse lie within the widest glow of its path or its outline.
5. Outline vertices span the contact side. Beyond the spread limit of Appendix A every outline vertex has alpha zero.
6. Vertices whose path point is under a plate have alpha zero.
7. With no active impulse the painter draws nothing, and a tick without a change requests no paint.
8. The buffers keep their identity over 60 frames with the same number of impulses.

**Files.** New: `ui/widget/constellation_activity_mesh.dart`, `constellation_activity_painter.dart`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/ui/widget/constellation_activity_painter_test.dart
```

New test. Appearance is judged by people in section 8.

---

### AE15 Activity on the halo layer's ticker

**Complexity:** complex. **Depends on:** AE14, `tentura-0yej6.3`.

**Description.** Let `ConstellationPresenceHaloLayer` take an optional timeline. Follow section 4.5: one controller, one wake-up handle that follows the deadline signal, a second `CustomPaint` with its own `RepaintBoundary` above the halos. The layer is built when a timeline exists, even without a presence cubit. This bead uses hand-made frames; AE16 connects the map.

**Acceptance criteria**

1. The layer is idle and mounted; a start 10 s ahead is added with no widget rebuild. No frame is scheduled until then; after 10 s the impulse is painted.
2. An earlier start replaces the armed wake-up; never more than one is pending.
3. With nobody online, no pending link and an empty timeline, no ticker runs. The same holds after an impulse ends.
4. Halos, pending link and activity together use one ticker.
5. While only halos animate, the activity painter does not paint. While only an impulse animates, the halo painter's owner is not rebuilt.
6. Reduced motion or `TickerMode` off in the middle of an impulse stops painting, the ticker and the wake-up. Turning it back shows nothing old.
7. Disposal cancels the wake-up and removes both listeners.
8. The halo and pending-link tests pass unchanged.

**Files.** Changed: `ui/widget/constellation_presence_halo_layer.dart`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/ui/widget/constellation_activity_layer_test.dart test/features/constellation/constellation_presence_test.dart test/features/constellation/constellation_screen_presence_test.dart test/features/constellation/constellation_field_unread_glow_highlight_test.dart
```

New test: `constellation_activity_layer_test.dart`.

---

### AE16 Connect activity to the map

**Complexity:** complex. **Depends on:** AE15, `tentura-0yej6.2`, `tentura-0yej6.7`.

**Description.** In `constellation_viewport_overlay.dart`, give the layer the real Field data and give the timeline its resolver: bodies, name plates, selected id, dimmed ids, collapsed clusters, drawn edges of the pair in either direction (pending-offer edges included), online ids, the real shapes, and the unread pulse start from `ConstellationFieldUnreadGlowLayer`. Every camera change, drag and layout transition makes the timeline quiet; a pan translates the fading route.

**Acceptance criteria**

1. A start is rejected when either end is off the map, off screen, in a collapsed cluster or dimmed.
2. With a drawn pending-offer edge the route is that edge, in either direction. Without a drawn edge it is a free route.
3. Outline points at four angles lie 2.5 to 6 px outside the real Request shape and the real Post shape.
4. For a selected Request the route ends at the selection ring.
5. A pan, a zoom, a node drag and a layout transition each end activity within 0.18 s. In the first frame after a 40 px pan the head has moved by 40 px.
6. An unread pulse that starts on the map suppresses the outline of an impulse on its way.
7. While an impulse runs, build counters of the graph body and the label layer do not change, and the edge picture layers are the same objects.
8. A tap reaches the node beneath an impulse.

**Files.** Changed: `ui/widget/constellation_viewport_overlay.dart`, `constellation_field_unread_glow_layer.dart`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/ui/widget/constellation_activity_map_test.dart test/features/constellation/constellation_edge_repaint_discipline_test.dart test/features/constellation/constellation_field_unread_glow_highlight_test.dart
```

New test: `constellation_activity_map_test.dart`.

---

### AE17 Live session: polling and cancellation

**Complexity:** complex. **Depends on:** AE08, AE09, AE12.

**Description.** Add `ConstellationActivitySession` in the domain layer: the live half of the state machine in section 4.4, over the case, the live planner, `WakeUpPort` and `ElapsedClockPort`. Its inputs are the conditions, the current ids and the allowed pairs; its output goes to a narrow interface that the timeline implements. AE19 connects it to the screen.

**Acceptance criteria.** All with fake clocks and controlled answers.

1. With all conditions true it reads once at start and then every 40 s. A slow answer never causes a second request at the same time.
2. For each condition alone: turning it off cancels the timer and clears output; an answer that arrives later has no effect; turning it on reads once at once.
3. A session created while hidden sends nothing.
4. An event due before the moment of return is not played; one due after it is.
5. An account change during a request drops the answer and all seen identities.
6. When a pair becomes disallowed between planning and start, it does not play; when it is active, it is removed at once.
7. After an error or a rate-limit answer the next read comes on schedule, and nothing is reported to the user.
8. With more than 400 ids it sends 400, those on screen first, in a stable order.
9. Disposal cancels the timer and ignores the open request.

**Files.** New: `domain/activity/constellation_activity_session.dart`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/domain/constellation_activity_session_test.dart
```

New test.

---

### AE18 Setting "Show activity on the Field", on by default

**Complexity:** medium. **Depends on:** none. Released together with AE19.

**Description.** Add a device-local boolean to `SettingsRepositoryPort`, its repository, mock and `SettingsCubit`, loaded in `hydrated`. A missing value means on: use the `getIsIntroEnabled` pattern. Add one row to the App section of Settings: `TenturaMenuTile` with a `Switch`. Update the two hand-written implementations of the port in the tests: `TestSettingsRepository` in `test/features/auth/auth_test_helpers.dart` and `FakeSettings` in `test/features/notification/fcm_case_test.dart`. Give the mock in `client_repository_mocks.dart` a usable default answer where the test environment hydrates the cubit.

- EN: "Show activity on the Field" / "Brief impulses show when people act on requests and posts you can see."
- RU: «Показывать активность на Поле» / «Короткие импульсы показывают, когда люди что-то делают с запросами и постами, которые вам видны.»

**Acceptance criteria**

1. `SettingsCubit.hydrated` over empty storage gives on; over a stored "off" it gives off.
2. Switching off and hydrating a new cubit over the same storage gives off.
3. A write that fails puts the switch back and shows the usual error.
4. Three quick taps end in the state of the last tap, in the cubit and in storage.
5. The row is in the App section in EN and RU. A tap on the row and a tap on the switch each change the state once.
6. At 375x667, RU, text scale 2.0, the row has no overflow.
7. The row is one semantics node with label and on/off state.

**Files.** Changed: `lib/features/settings/` (port, repository, cubit, state, screen), `lib/data/repository/mock/client_repository_mocks.dart`, both ARB files, the two test files above.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/settings/field_activity_setting_test.dart test/features/notification/fcm_case_test.dart test/features/auth/auth_recovery_test.dart test/l10n/arb_l10n_consistency_test.dart
```

New test: `field_activity_setting_test.dart`.

---

### AE19 Live activity on the Field screen

**Complexity:** complex. **Depends on:** AE16, AE17, AE18.

**Description.** Create the session and a small mode cubit in `ConstellationScreen`, next to the presence cubit. Feed it: combined store visibility (AE08), account, map mode, setting, reduced motion, `TickerMode`; the ids of non-muted Requests and Posts on the map; the allowed pairs after every change of the Field. Make the timeline quiet for Arranging, composer, tag view, forward-tree overlay, and an open sheet, dialog or focused text field. Give the store a public view of the mutes made in this session and make it report both mute and unmute; today the set is private and unmute is silent.

**Acceptance criteria**

1. Real path: a JSON answer of the AE07 fixture goes through `RemoteApiService`, repository, session and timeline; after the clock moves, an impulse is painted between the right person and Request.
2. Lifecycle `hidden` through the test binding, another Home tab, a covering route, list mode, the setting and reduced motion each stop requests. Each return gives one request.
3. A muted Request is not in the variables. Muting, blocking the person and hiding the Request while an impulse is active remove it in the next frame. After unmuting, the next request contains the id again.
4. An own event in the answer is not painted.
5. Opening a sheet and focusing the search field make activity quiet; impulses missed meanwhile do not appear.
6. The mode cubit emits nothing for a poll with events.
7. Widgets reach the session through a use case or cubit; the boundary test covers `ConstellationActivityPort`.

**Files.** New: `ui/bloc/constellation_activity_cubit.dart` and state. Changed: `ui/screen/constellation_screen.dart`, `constellation_body.dart`, `constellation_viewport_overlay.dart`, `domain/use_case/constellation_field_store_case.dart`, `test/architecture/constellation_ui_use_case_boundary_test.dart`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/constellation_screen_activity_test.dart test/features/constellation/constellation_field_store_case_test.dart test/features/constellation/constellation_screen_presence_test.dart test/architecture/constellation_ui_use_case_boundary_test.dart
```

New test: `constellation_screen_activity_test.dart`.

---

### AE20 Replay session

**Complexity:** complex. **Depends on:** AE10, AE19.

**Description.** Add the replay half of the state machine in section 4.4 to the session and the mode cubit: load once, play 25 s, stop, empty, error, rate limit. Live polling pauses. Progress and end come from `WakeUpPort`; the progress value changes at most four times a second. The replay works when the setting is off, because the user asked for it. It does not start under reduced motion.

**Acceptance criteria.** With fake clocks and controlled answers.

1. Starting sends one request with `replay: true`. A second start while loading or playing sends none.
2. A live answer that arrives after the replay started is ignored. No live request is sent until the replay has ended; then one follows if the setting is on, none if it is off.
3. The replay ends after 25 s, also with one event in total and also with no event in the last 20 s. Progress and clock advance through the gap.
4. Stopping while loading ignores the late answer.
5. Quiet, `hidden`, another tab, a covering route, an account change and reduced motion each end the replay; it does not resume.
6. The viewer's own events play. Muted objects and disallowed pairs do not.
7. An empty answer, an error and a rate-limit answer each give their own message state and never the running state.
8. After the end no wake-up and no ticker remain.

**Files.** Changed: `domain/activity/constellation_activity_session.dart`, `ui/bloc/constellation_activity_cubit.dart` and state, `ui/screen/constellation_screen.dart`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/constellation_activity_replay_session_test.dart test/features/constellation/domain/constellation_activity_session_test.dart test/features/constellation/constellation_screen_activity_test.dart
```

New test: `constellation_activity_replay_session_test.dart`.

---

### AE21 Replay controls

**Complexity:** medium. **Depends on:** AE20.

**Description.** Add "Replay last 24 h" to `_ConstellationOverflowAction` for both bars, in map mode. While a replay runs, show a strip in the slot of `ConstellationForwardTreeOverlayBar`, built like it: the time being replayed, a thin progress bar and a Stop button. The time is shown in the device's time zone and locale. `{time}` gets placeholder metadata in both ARB files.

| Place | EN | RU |
|---|---|---|
| Menu | Replay last 24 h | Повторить последние 24 часа |
| Strip | Activity at {time} | Активность в {time} |
| Stop | Stop replay | Остановить повтор |
| Empty | No visible activity in the last 24 hours. | За последние 24 часа видимой активности не было. |
| Error | Couldn't load activity. Try again. | Не удалось загрузить активность. Попробуйте ещё раз. |
| Limit | Too many replays. Try again later. | Слишком много повторов. Попробуйте позже. |
| Reduced motion | Unavailable while reduced motion is on. | Недоступно, пока включено уменьшение движения. |

**Acceptance criteria**

1. Real path: a tap on the item at 375x667 sends the request through the AE07 fixture; the strip appears, an impulse of the answer is painted, and after 25 s the strip is gone.
2. The item is in the menu at 375 px and at 1280 px in map mode, and not in list mode. No replay control is on the map before a replay starts.
3. Stop removes the strip in the next frame. A tap on Stop while loading does the same, and a late answer shows nothing.
4. The empty, error and limit messages appear without the strip.
5. Under reduced motion the item is disabled and shows its explanation.
6. A build counter on the graph body does not change while the strip advances.
7. At 375x667, RU, text scale 2.0, the strip has no overflow and Stop is at least 48 px high.
8. Stop has a semantic label. The changing time is not a live region.

**Files.** New: `ui/widget/constellation_activity_replay_bar.dart`. Changed: `ui/widget/constellation_app_bar.dart`, `constellation_body.dart`, both ARB files.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/constellation_activity_replay_bar_test.dart test/features/constellation/constellation_app_bar_test.dart test/l10n/arb_l10n_consistency_test.dart
```

New test: `constellation_activity_replay_bar_test.dart`.

---

### AE22 Legend and Field documentation

**Complexity:** medium. **Depends on:** AE21.

**Description.** Add one row to the Field legend with a still sample drawn by the AE14 painter at mid-travel. EN: "Someone acted on this request or post". RU: «Кто-то что-то сделал с этим запросом или постом». The row is hidden when the setting is off or reduced motion is on.

In `docs/features/constellation.md`, add what is shown, who may see which event, what can be inferred (section 3.6), pacing, quiet rules, setting and replay. The rule "No third-party participation statements" stays as it is for previews and discovery payloads. Record activity beside it as a separate, approved exception with the rules of section 3.4 and the owner's answers from section 7. Add the strip to `docs/client-ui-inventory.md`.

**Acceptance criteria**

1. The Field legend shows the row in EN and RU; the graph legend outside the Field does not.
2. The sample uses the activity painter in light and dark, and no ticker runs.
3. With the setting off, or under reduced motion, the row is absent.
4. At 375x667, RU, text scale 2.0, the legend has no overflow.

The reviewer reads the documentation part; no test asserts prose.

**Files.** Changed: `lib/features/graph/ui/widget/graph_legend_content.dart`, both ARB files, the two documents.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/graph/ui/widget/graph_legend_content_test.dart test/l10n/arb_l10n_consistency_test.dart
```

## 7. Owner decisions

The beads use the strict default. A different answer changes only what is named.

1. **Who sees that a helper was admitted?** Default: people who may read the Request's involvement. The wider choice is everyone who can open the Request; it changes one condition in AE03. Decide before AE03 starts, or keep the default.
2. **People who are on your Field only through a private bond or a temporary forward cause no impulse** (D5). Allowing them is a wider disclosure than member lines have today.
3. **What can be inferred** (section 3.6). The plan accepts it with coarse slots and limits.
4. **Muted objects are silent in the replay too** (D7).

## 8. Checks outside bead gates

These need a browser, a clock, a real device or a merged tree.

**Before the push that contains AE18 to AE21 (manager)**

1. **Browser** (`scripts/run_client_integration_web_local.sh`), two real accounts:
   - A message by one starts an impulse for the other at most 60 s later.
   - Switching the browser tab away stops activity requests; the check counts requests for two minutes. Coming back sends one.
   - Opening the app in a background tab sends none.
   - Reduced motion switched on during an impulse and during a replay stops both.
   - A touch pan stops a replay. Focus and Tab order of the strip work.
2. **Cost, compared with the same build with the setting off.** Desktop and phone size, shipped wasm build. Count activity repaints, frames, requests and script time. Cases: idle; only halos; only the pending link; a dense Field; a sparse replay; six impulses at once. Limits: idle adds no frames and only the polls; six impulses add at most 1 ms script time per frame at the median. The Field has other sources of frames, such as halos and time labels, so an absolute "zero frames" is no criterion.
3. **One real phone:** a replay stays smooth, and the phone does not become warm in five minutes of live activity.
4. **Appearance by eye** in both themes, against the accepted videos: five minutes of a normal hour and one replay. This replaces pixel tests.

**Release checklist**

| Step | Command or rule |
|---|---|
| Code generation in a fresh worktree | GraphQL, Injectable, freezed, l10n |
| Localisation | `scripts/check-client-l10n.sh` |
| Migration number still free, upgrade from the released head works | resolve again at landing; never reuse a number |
| Coverage totals and digest after the final merge | recompute; every MCP bead edits the same file |
| MCP parity | `scripts/run_with_test_cleanup.sh -- bash -c 'cd packages/server && dart tool/check_mcp_coverage.dart'` |
| Document drift | `scripts/check-doc-drift.sh` |
| Client version | one bump for the whole push with `scripts/bump_client_version.sh`; no raise of the minimum version, because the feature is optional |
| Final gate | `scripts/prepush_ci_check.sh` |

**One QA ticket** for the block after landing: 375x667 and desktop, light and dark, EN and RU, setting off and on, reduced motion, replay, a muted Request, a blocked person, a declined offer.

## 9. Order, conflicts and risks

AE01 to AE14, AE17 and AE18 need nothing from `tentura-0yej6`. If that epic is late, the lane can do AE17 and AE18 before AE15; the rule "one push" for AE18 stays.

| Area | Beads | Possible conflict |
|---|---|---|
| `packages/server` | AE01-AE06 | MCP beads touch `custom_types.dart` and `root_router.dart` |
| Field snapshot SQL | AE02 | `tentura-0yej6.1` edits the same reader. Do not run at the same time |
| Coverage manifest | AE07 | every MCP bead |
| Field store and body | AE08, AE19 | `tentura-0yej6.2` |
| Halo layer and overlay | AE15, AE16 | `tentura-0yej6.3`, `.5`, `.7` |
| ARB files | AE18, AE21, AE22 | merge as a JSON union |

| Risk | Answer |
|---|---|
| The endpoint becomes a side channel | Existing rules reused, compared with the originals in tests (AE01); objects checked again on the server (AE02); coarse slots, fixed windows and limits (AE06). |
| The read is too slow | Function calls are counted in AE03 to AE05, and checkpoint P blocks the endpoint. |
| A stale impulse shows something no longer allowed | One generation counter and immediate removal of pairs (AE17, AE19). |
| The effect becomes irritating | At most 6 a minute, one per pair a minute, quiet while the user works, one switch. Do not raise the limits for demos; the replay is for demos. |
| Dense phone maps | Some names cannot be avoided. The impulse fades under the plate, and the outline shows the event. |

**Not in scope:** sounds, counters, a lasting trace, colour or shape by event type, push delivery of events, server-side storage of the setting, and slowing down a pair that keeps firing.

## 10. Changes after the Astra review

| Finding | Result |
|---|---|
| 1 Forwards wider than the graph | Accepted. Involvement check added, admitted members only for Posts, one shared rule (AE01). |
| 2 Admissions too wide | Accepted. Involvement check and the member-web rule for every actor (D4, D5). |
| 3 Ids are not eligibility | Accepted (section 3.3, AE02), including mutes on the server. The Field's ranking, caps and filters are not repeated: they grant no access. |
| 4 Room rule | Accepted. No divergence exists today, but nothing in the database prevents it; the read uses the stricter of both rules (AE01). |
| 5 Inference | Accepted. Slots, fixed windows, limits, and an honest statement (section 3.6). |
| 6 Hidden tab | Accepted. `setVisible` of the store had no production caller (AE08). |
| 7 Time | Accepted. Server instants kept, monotonic clock, 60 s as a hard limit (section 4.3). |
| 8 Bounded work | Accepted. Call counts in gates, checkpoint P before the endpoint. |
| 9 Offer history | Accepted. The offer's own status decides; admission history is not consulted. |
| 10 Bead size | Accepted. 22 beads with real dependencies. |
| 11 Idle timeline | Accepted. Separate deadline signal; replay end independent of frames (AE12, AE15, AE20). |
| 12 Cancellation | Accepted, with one exception. An event that happened shortly before a return and is due after it still plays: it was not missed, it is on time. |
| 13 Settings | Accepted. Both test implementations named; AE18 ships with AE19. |
| 14 Criteria | Accepted for the default route, glow and pixel tests. Rejected for the path length: the longest candidate is 1.37 times the distance for centres at least 50 px apart, so the limit (now 1.4) follows from Appendix C. |
| 15 Gates | Accepted, with one exception: no test asserts that documentation was updated. Such a test would only repeat the text. |
| 16 MCP row | Accepted. Complete row and its own assertion (section 3.7, AE07). |
| 17 Release steps | Accepted (section 8). |
| 18 Measurements | Accepted. Comparison with the setting off, no absolute zero-frame rule, 60 s kept. |

## Appendix A. Drawing parameters

Logical pixels on screen. Radii are half-widths from the centre line. "Clear" is where a soft edge reaches zero. `d` is the distance behind the centre of the point, `x` the distance from the centre of the wake and `g` its thickness (0 to 1).

| Common | |
|---|---|
| Wake `g` | centred 6 px behind the point; ahead `exp(-x²/130)`, behind `0.7 exp(-x²/800) + 0.3 exp(-x/36)` |
| Sender flash | 0.46 s, gathers toward the departure point; 3 to 4.5 px outside the body or the online halo |
| Travel | starts at 0.16 s; 0.55 s + length / 520 px/s, held between 0.75 and 1.10 s; 55 % linear, 45 % cosine |
| Point | appears in 0.14 s; absorbed in 0.2 s after landing |
| Object outline | starts 0.12 s before landing, lasts 0.85 s, moves outward from 2.5 to at most 6 px |
| Fibre | gone 0.75 s after landing; whole impulse 1.66 to 2.01 s |
| Trace after a replay | none |

| Light (normal blending) | |
|---|---|
| Point | `onBrandContainer` (`#001E30`), radius 3.0, 100 %, soft edge 0.7 |
| Rim | `bg` (`#EFF3F8`), radius 4.6, 100 %, soft edge 0.7, under the fibre |
| Fibre | `#004162` = lerp(`brand`, `onBrandContainer`, 0.5); half-width 0.6, clear at 1.3; 34 % + 28 % × `exp(-d/90)` |
| Wake | fibre colour, + 14 % × g, half-width + 0.4 g |
| Glow | `#2A9BE0` (new token), 6 % along the fibre + 30 % × g; flat to 1.2 + 1.4 g, clear at 3.2 + 4.0 g |
| Object outline | fibre colour, 70 % at the contact; half-width 1.2 there to 0.7 far away, clear 0.9 further out; spread 0.7 to 1.8 rad |
| Sender flash | fibre colour, 30 %, half-width 0.6, clear at 1.5 |

| Dark (rim in normal blending, the rest `BlendMode.plus`) | |
|---|---|
| Ink | about `#91B8DC` = lerp(`graphEdgePath`, `brand`, 0.5) |
| Point | radius 3.0, 90 %, soft edge 0.8 |
| Rim | `bg` (`#0E1216`), radius 4.6, soft edge 0.7, drawn first |
| Fibre and wake | 26 % + 22 % × `exp(-d/120)` + 50 % × g in the centre; clear at 3.2 + 4.3 g. The bright line ends in the point; only glow runs ahead |
| Share of the glow in that | 6 % + 30 % × g; on an existing edge 48 % × g |
| Object outline | 75 %, shoulder 1.2 at 28 %, clear at 4.5; spread 0.7 to 1.8 rad |
| Sender flash | 50 % |

## Appendix B. Pacing

| | Live | Replay |
|---|---|---|
| Length | continuous, at most 60 s behind | 25 s |
| Same pair | 60 s | 2.2 s |
| Same object | 6 s | 0.5 s |
| Any two starts | 2.5 s | 0.2 s |
| Starts | 6 per minute | 90 in total |
| At once | 2 | 6 |
| Impulse length used for "at once" | 2.1 s | 2.1 s |

## Appendix C. Route scoring

A free route is one quadratic Bézier curve between the two centres, cut at the bodies.

- Bow: `bow = clamp(0.16 × distance, 8, 64)` px. Candidates have a side factor of ±1, ±0.5, ±1.8 or ±2.6 and a control point at 0.5, 0.25 or 0.75 of the way. The control point lies `2 × bow × side` off the straight line. The lowest cost wins; on equal cost the earlier side wins, in the order +1, -1, +0.5, -0.5, +1.8, -1.8, +2.6, -2.6. With no obstacle that is side +0.5 at 0.5, the default.
- Bodies: at 21 steps (2/24 to 22/24 of the curve), each other body closer than its radius + 6 px costs 4.
- Name plates, grown by 6 px: at 47 steps (1/48 to 47/48), each plate over the sample costs 0.5, or 1.5 when the step is past 0.66. Samples inside either end body are skipped.
- Bend: 0.8 × |side|. Off-centre control point: 2 × |position - 0.5|. Middle of the curve closer than 8 px to the viewport edge: 20.
- Over equal length, a body therefore costs 4 times as much as a plate, and 1.3 times in the last third.
- Without cutting, the longest candidate (side 2.6) is 1.37 times the distance between the centres when they are at least 50 px apart. Closer than that, the 8 px minimum can make it longer.
- The path starts and ends 3 px outside the bodies. It fades to zero within 5 px of another body and within 3 px of a name plate.
- An existing edge is used as drawn and is never scored.
- The lit centre of the outline searches both ways in 5 degree steps, up to 150 degrees, for an angle that no plate covers, and then goes 10 degrees further.

The prototype source is in the design evidence folder, outside the repository. It is not code to copy as is: it scores the route again on each frame and contains rejected variants and a demo clock. The appendices are meant to be enough without it.
