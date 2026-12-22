# Activity edges on the Field: implementation plan

Status: plan, 2026-12-22. The owner has accepted the design. No code exists in the app yet.

When a person on the Field does something towards a Request or Post on the Field, a small impulse travels from the person to that object and fades. The effect lasts about two seconds. It shows that the network is alive, and it must never become irritating.

## 1. Fixed inputs

**Owner decisions**

- On by default, at a calm intensity, with a setting to switch it off.
- Six facts cause an impulse: message, reaction, help offer, admission, forward, status change. All look the same: one muted colour, no arrowheads, no colour by type.
- Impulses may be up to 60 s late. The client polls once per 30-60 s while the Field is open.
- Only a visible person to a visible Request or Post. No content is disclosed.
- The viewer's own actions are hidden live and shown in the replay.
- "Replay last 24 h" takes 20-30 s. On a phone its control is in the overflow menu.
- Nothing runs under reduced motion or on a hidden tab. The effect goes quiet while the user pans or arranges.
- Performance is critical: one paint layer, no widget rebuilds, ticker stopped when idle.

**Accepted look:** light variant A and the final dark theme. The exact numbers are in Appendix A, so workers do not need files outside the repository.

**Pacing:** Appendix B.

## 2. Decisions made in this plan

| | Decision | Reason |
|---|---|---|
| D1 | The server returns only who, where and when. It does not return the type of event, the recipient of a forward or any row id. | Drawing never uses the type. Without it, the payload cannot say "X offered help" or "X forwarded this". |
| D2 | Each kind of event has its own read rule (section 3.3). If one source is unreadable to the viewer, the event is silently absent. | The endpoint must not become a way to learn a fact that the Request screen withholds. |
| D3 | Forwards and help offers are shown only to participants of that Request's forward chain. | This is the rule `BeaconForwardGraphCase` uses for showing every live edge. It is stricter than `beacon_can_read_involvement`. |
| D4 | The client sends the ids of the objects on its map. The server never scans the whole network. | This bounds the query and avoids a second copy of the Field composition rules. |
| D5 | Muted Requests get no live impulse and no replay impulse. The client leaves them out of the ids. | Mute already means "do not draw my attention here". The mute predicate is not copied to a new place. |
| D6 | The setting is stored on the device, like the other App settings. | No server change. A calm phone and a lively desktop can coexist. |
| D7 | Activity runs on the ticker of `ConstellationPresenceHaloLayer`. No second ticker is added. | Epic `tentura-0yej6` makes that layer the single clock for live signals. |
| D8 | No MCP tool. The operation gets an `excluded` row in the coverage manifest. | See section 3.6. |
| D9 | The light glow `#2A9BE0` becomes one named design-system token. All other colours come from existing tokens. | `FINAL.md` needs this one new colour. |

## 3. Server

### 3.1 Existing code to extend

| Purpose | Code (under `packages/server/`) |
|---|---|
| Batched, authorised read by ids | `lib/data/repository/constellation_field_requests_repository.dart`, `lib/domain/port/constellation_field_requests_port.dart`, `lib/domain/use_case/constellation_field_requests_case.dart` |
| V2 query and id cap | `lib/api/controllers/graphql/query/query_constellation_field_requests.dart`, `_queries_all.dart`, `lib/api/root_router.dart`, `custom_types.dart`, `mappers/constellation_gql_maps.dart` |
| People the Field shows | `lib/data/repository/field_population_sql.dart` (`fieldPopulationCtesSql`); `watchablePeerIds` in `user_presence_repository.dart` is the closest consumer |
| Content access for many ids | SQL function `public.beacon_readable_ids(viewer, ids)` |
| Discussion access | SQL function `public.beacon_effective_admission(beacon, viewer)` |
| Blocks | SQL function `public.block_hides(a, b)`; check both directions |
| Chain participant | `lib/domain/use_case/beacon_forward_graph_case.dart` |
| Caps | `lib/consts/constellation_consts.dart` |

Attention tables are not a source. They record what the viewer was told, not what happened, so using them would mix read state into this feature.

### 3.2 Contract

```graphql
constellationActivity(beaconIds: [String!]!, sinceSeconds: Int!): ConstellationActivity!

type ConstellationActivity {
  asOf: String!                 # server clock, ISO 8601 UTC
  events: [ConstellationActivityEvent!]!
}
type ConstellationActivityEvent { personId: String!  beaconId: String!  at: String! }
```

- The viewer comes only from the JWT. The trust context is the constant the other Field reads use.
- `sinceSeconds` is relative to the server clock, so a wrong device clock changes nothing. It is clamped to 1..86400.
- `beaconIds`: duplicates and blanks are dropped. More than `kConstellationActivityMaxBeacons` (400) is an `ArgumentError`, as in the by-ids query. An empty list returns no events and runs no SQL.
- Unknown, unreadable, deleted and empty ids all give the same result: no events. There is no per-id error.
- One row per (person, object) for a window up to 300 s, holding the latest time. For longer windows, one row per (person, object, 15 minutes). Newest first, at most 1000 rows.
- `events` includes the viewer's own events. The client decides when to show them.

### 3.3 Who may see which event

The object must first pass `beacon_readable_ids`. After that:

| Event | Source rows | Extra rule for the viewer | Person shown |
|---|---|---|---|
| Published, status changed | `beacon_activity_event`, types `beaconPublished` and `beaconLifecycleChanged`, `visibility = 0`, `actor_id` not null | none | the actor |
| Admission | `beacon_help_offer_admission_event`: the latest row of the pair, action 0 or 1, and the person still has `beacon_participant.room_access = 3` | none. `BeaconMemberWebsRepository` already shows these members to content readers | the admitted helper, never the admin |
| Help offer | latest `offered` row in `beacon_commitment_event`, and `beacon_help_offer.status = 0` now | chain participant | the helper |
| Forward | `beacon_forward_edge`, `cancelled_at IS NULL` | chain participant | the sender, never the recipient |
| Message | `beacon_room_message` in General (`thread_item_id IS NULL`), with an author, no `system_message_kind`, and not a membership line (`kBeaconRoomMembershipLineMarkers`) | `beacon_effective_admission` | the author |
| Reaction | `beacon_room_message_reaction` on such a message | `beacon_effective_admission` | the person who reacted |

**Chain participant** means one of: the author; the sender or recipient of a live forward edge; a person with any help offer on this object; an admitted member or steward. AE02 must match `BeaconForwardGraphCase`, and its test compares the two.

**Never returned**

- A declined, removed or withdrawn offer. A decline or remove as the latest admission row, or coordination `response_type = 4` (not suitable), also hides the offer from the author.
- A cancelled forward. A forward rejected by its recipient *is* still returned, because its disappearance would tell the sender's side about the rejection. No recipient is named in either case.
- Any event of a person blocked in either direction, of a deleted account, or of a person outside visible ∪ bond ∪ temporary ∪ viewer.
- Anything from Questions or other item threads, system lines and drafts.

A help offer that was shown live and declined afterwards is missing from a later replay. This is intended: the replay reads the current state.

### 3.4 One statement

The read is a single SQL statement with a constant number of round trips, whatever the number of ids, events or people.

```
ids            unnest($ids)
facts          UNION ALL of the six sources: range scans by beacon id and created_at >= $since,
               each row tagged with its tier (content / chain / discussion)
readable       beacon_readable_ids($viewer, distinct beacon ids that have facts)
chain          readable ids with chain facts where the viewer is a participant (set-wise)
discussion     readable ids with discussion facts where beacon_effective_admission(...)
allowed        facts joined to readable / chain / discussion by tier
visible,bond,temporary   fieldPopulationCtesSql, used only behind
               WHERE (SELECT EXISTS (SELECT 1 FROM allowed))
result         allowed x people, block_hides both ways, DISTINCT ON buckets, LIMIT 1000
```

Three points matter for cost:

1. Authorisation functions run only for objects that have events in the window, not for all ids.
2. The person-visibility functions reach MeritRank and are the expensive part. The uncorrelated `EXISTS` becomes a one-time filter, so a quiet poll never calls them. AE01 tests this with a stub function that counts its calls.
3. `beacon.last_activity_at` can skip objects with no recent message, reaction or forward. Use it only for those three sources. The triggers in migrations 0209 and 0254 do not cover the other three.

**Index.** Reactions have no index on time: only the primary key and the unique `(message_id, user_id, emoji)` exist. AE02 adds `beacon_room_message_reaction (created_at)` in a new migration with the next free number. The other sources already have an index that starts with the beacon id.

### 3.5 Load

One poll per 45 s per open, visible Field. A quiet poll is one indexed statement. The replay is one request per tap with a 24 h window. It is not cached on the server, because its result depends on the viewer.

### 3.6 MCP coverage

The coverage test requires a row for every client GraphQL operation. This plan records `gql.ConstellationActivityFetch` as:

- `status: excluded`, `exclusion: internal/dev`, `tools: []`
- reason: "Timing feed for a decorative Field animation. Polled by an agent it becomes a per-person activity log; the underlying facts stay available through the per-Request tools."

The allowed categories have no better fit. `gql.GraphFetch` and `gql.RatingFetch` already use `internal/dev` for a disclosure reason. Files that change together:

- `docs/plans/mcp-coverage.json`
- `docs/plans/mcp-coverage.md` (row and recomputed totals)
- `docs/plans/statement-search/baselines.json`, which freezes the SHA-256 of the JSON file and is checked by `test/statement_search/a01_inventory_test.dart`

## 4. Client

Paths are under `packages/client/lib/features/constellation/` unless they start with `lib/`.

### 4.1 Data flow

```
ConstellationActivityPort -> ConstellationActivityCase -> ConstellationActivityCubit
   (V2 read)                  (poll + replay read)         (when to run, what to hide)
                                                                 |
   planner (pure Dart) <-----------------------------------------+
        |
   ActivityTimeline (ChangeNotifier: active impulses at time t)
        |
   ConstellationPresenceHaloLayer: one ticker -> halos + activity painter
```

The cubit state holds only the mode (off, live, replay loading, replay running, replay empty, replay failed). Impulses never go through cubit state, because each emission would rebuild widgets.

### 4.2 Existing code to extend

| Need | Reuse |
|---|---|
| Read, case, mock | `domain/port/constellation_mutual_trust_port.dart`, `data/repository/constellation_mutual_trust_repository.dart` and `_mock.dart`, `domain/use_case/constellation_mutual_trust_case.dart` |
| V2 routing | `_tenturaDirectOperationNames` in `lib/data/service/remote_api_client/build_client.dart` |
| Time and timers | `ClockPort`, `WakeUpPort` |
| Field shown or hidden | `ConstellationFieldStoreCase.visibilityChanges`; `_syncVisibility` in `ui/screen/constellation_screen.dart`; `ConstellationPresenceCubit.setVisible` as the pattern |
| Ticker | `_pulse` and `_syncTicker` in `ui/widget/constellation_presence_halo_layer.dart` |
| Bodies and name plates on screen | `ConstellationPresentationFrame.bodies`, `.labels` |
| Edges that are drawn now | `edgeKindByPair` in `ui/scene/constellation_scene_controller.dart` |
| Halo and selection-ring sizes | `constellationPresenceHaloGeometry`, `constellationNodeRingGeometry` |
| Unread pulse start | the `added` ids in `ConstellationFieldUnreadGlowLayer.didUpdateWidget` |
| Overflow menu | `_ConstellationOverflowAction` in `ui/widget/constellation_app_bar.dart`, shared by the compact and wide bars |
| Replay strip on the map | `ui/widget/constellation_forward_tree_overlay_bar.dart` (`TenturaTechCard(floating: true)`) and its slot in `constellation_body.dart` |
| Default-on setting | `getIsIntroEnabled` in `lib/features/settings/data/repository/settings_repository.dart`. `_readDeviceFlag` defaults to off and does not fit |
| Settings row | `TenturaMenuTile` with a `Switch`, as in `noisy_wall_tile.dart` |

The slot is in `ui/widget/constellation_viewport_overlay.dart`, directly after the presence halos and before the new-person ring. Impulses are then above edges and halos and below rings and name plates.

New widgets: only the replay strip. The layer is extended, not duplicated.

### 4.3 One ticker

After `tentura-0yej6.3`, the halo layer has one controller for halos and the pending-offer link and can run with nobody online. Activity adds one more reason to run it:

- `run = !reduceMotion && (halo on screen || pending link on screen || timeline.isAnimating)`.
- The controller goes back and forth, so its value cannot measure time. On each tick the layer passes the scheduler's frame time to the timeline.
- Halos and activity are two `CustomPaint`s, each in its own `RepaintBoundary`. The activity painter repaints on the timeline only.
- With no active impulse there is no activity repaint and no reason to tick. One `WakeUpPort` handle is set for the next planned start.

### 4.4 When activity runs

Live polling needs all of: Field visible, tab visible, map mode, setting on, no reduced motion. If any becomes false, the timer is cancelled, planned impulses are dropped and a late response is ignored. When all are true again, polling starts afresh and nothing missed is replayed.

- Poll every 45 s. Requests never overlap. After a failure, wait for the next poll and show no error.
- The live window is always 60 s. Polls overlap by 15 s, and events already seen (same person, object and time) are dropped.
- An event is shown 50 s after it happened, or up to 10 s later when pacing requires it. This keeps the natural rhythm, stays within the 60 s the owner allowed, and leaves 5 s for the response. Events that arrive too late are dropped. Do not spread events evenly.

**Quiet.** Active impulses fade within 0.18 s and planned ones that fall due are dropped, never caught up, while any of these holds: pointer pan or zoom, node drag, layout transition, Arranging, composer, tag view, forward-tree overlay, or an open sheet, dialog or focused text field. A replay stops for good.

**During that fade** the impulse keeps its route and moves with the map, so it does not jump. Routes are chosen once per impulse and never scored again.

**Skipped pairs:** either end is off the map, off screen, inside a collapsed cluster or dimmed; the viewer's own events in live mode; muted objects.

### 4.5 Drawing rules

- If an edge between the pair is drawn now (either direction), the impulse follows it and never bends it. Attachment edges are drawn only around a selection, so most routes are free curves.
- A free curve is scored against bodies and name plates. Crossing a body costs four times as much as passing under a plate.
- The outline follows the object's real shape. `tentura-0yej6.7` changes Requests to larger rounded squares and Posts to speech bubbles, so AE10 takes the outline from that shape code.
- Selected object: the impulse ends at the selection ring, and the outline is outside it at 60 %.
- Unread pulse first: no outline. Unread pulse during an outline: the outline leaves within 0.18 s.
- Several arrivals at one object draw one outline with the maximum strength at each angle.

### 4.6 Accessibility

The effect is decoration and has no semantics. The replay strip is a normal control with labels. Under reduced motion the menu item is disabled with a short explanation, and the setting stays available.

## 5. Dependencies outside this epic

| Bead | Why | Needed by |
|---|---|---|
| `tentura-0yej6.2` | pending-offer edge in `edgeKindByPair`; `viewerMuted` on the client | AE10, AE11 |
| `tentura-0yej6.3` | the halo layer is the single ticker and works with nobody online | AE10 |
| `tentura-0yej6.7` | new Request and Post shapes and sizes | AE10 |

All three wait on `tentura-99ugy.42`, directly or through `tentura-0yej6.1`. AE01 to AE09 depend on none of them and can run first. If a bead of 0yej6 changes, re-read AE10 and AE11 before starting them.

`tentura-0yej6.5` (24 h active glow) is independent. Impulses do not change that glow.

## 6. Beads

Suggested epic title: "Field activity edges". All beads run on one lane in the order AE01 to AE13. The "Depends on" lines list only real needs.

Conventions for every bead:

- Test paths are relative to the package. Files marked **new** are created by the bead.
- Recipe: `tdd-loop-complex-no-context` for complex and `tdd-loop-medium-no-context` for medium. No bead is `simple`: every one crosses layers or adds user-visible behaviour.
- Extend the widgets, ports and tests named in the brief. A parallel widget, ticker, timer or predicate is a defect.
- Do not bump the client version. Do not add golden, timing, performance or browser tests.
- Colours, sizes and text styles come from design-system tokens.

| Bead | Title | Complexity | Depends on |
|---|---|---|---|
| AE01 | Server: read public activity for many objects in one statement | complex | - |
| AE02 | Server: add chain and discussion events under their own rules | complex | AE01 |
| AE03 | Server: `constellationActivity` query | medium | AE02 |
| AE04 | Client: activity port, repository and case | medium | AE03 |
| AE05 | Setting "Show activity on the Field", on by default | medium | - |
| AE06 | Live and replay planner | medium | - |
| AE07 | Impulse routes and contact points | complex | - |
| AE08 | Impulse timeline | medium | AE06, AE07 |
| AE09 | Look, mesh and painter for both themes | complex | AE07, AE08 |
| AE10 | Activity on the halo layer's ticker | complex | AE09, 0yej6.2, 0yej6.3, 0yej6.7 |
| AE11 | Live activity while the Field is open | complex | AE04, AE05, AE10 |
| AE12 | Replay the last 24 hours | complex | AE11 |
| AE13 | Legend and Field documentation | medium | AE12 |

---

### AE01 Server: read public activity for many objects in one statement

**Complexity:** complex. **Depends on:** none.

**Description.** Add `ConstellationActivityPort` with one method (viewer, context, beacon ids, since) and its Postgres repository. Return person id, object id and time, plus the database time of the read. Implement the statement of section 3.4 with the content tier only: published, status changed and admission (section 3.3). Reuse `fieldPopulationCtesSql`, `beacon_readable_ids` and `block_hides`; do not write a second visibility rule. Order the CTEs so that person visibility is evaluated only when an allowed event exists. Leave the source list easy to extend, because AE02 adds four sources. Register the repository and a mock as the mutual-trust read does. No GraphQL in this bead.

**Acceptance criteria**

1. In a Postgres test, one call with three readable objects returns the actor of a publication, the actor of a status change and an admitted helper, each with the correct object id and time.
2. An unreadable object, an unknown id and a deleted object give no rows and no error.
3. These give no rows: an event with null `actor_id`; a room-visibility event (`visibility = 1`); an admission followed by a decline or remove; an admitted person whose `room_access` is no longer 3.
4. An admission returns the helper and never the person who admitted them.
5. An event by a person the Field does not show gives no row. The same holds after a block in either direction and for a deleted account. A viewer's own event is returned.
6. Two events of one pair inside a 60 s window give one row with the later time. With a 24 h window, events 20 minutes apart or more give separate rows and events in the same 15-minute bucket give one.
7. A statement counter records exactly one statement for 1 id and for 50 ids with events.
8. With a counting stub for the person-visibility function, a window with no events calls it zero times.
9. An empty id list runs no statement.

**Files.** New: `lib/domain/port/constellation_activity_port.dart`, `lib/domain/entity/constellation_activity.dart`, `lib/data/repository/constellation_activity_repository.dart`, `test/support/mocks/constellation_activity_repository_mock.dart`. Changed: `lib/consts/constellation_consts.dart`, `test/support/test_dependency_graph_expectations.dart`.

**Test patterns.** `test/data/repository/constellation_mutual_trust_repository_pg_test.dart` (visibility stub), `test/api/controllers/websocket/presence_watch_query_count_pg_test.dart` (statement counter).

```
alloy_test_cmd: scripts/run_tests.sh server-files test/data/repository/constellation_activity_repository_pg_test.dart test/app/test_dependency_graph_pg_test.dart
```

New test: `constellation_activity_repository_pg_test.dart`.

---

### AE02 Server: add chain and discussion events under their own rules

**Complexity:** complex. **Depends on:** AE01.

**Description.** Extend the AE01 statement with help offers and forwards (chain participants only) and with General messages and their reactions (effective admission only), as in section 3.3. The chain rule must match `BeaconForwardGraphCase`: author, sender or recipient of a live edge, anyone with a help offer, admitted members and stewards. Compute it set-wise in SQL. Add a migration with the next free number that creates an index on `beacon_room_message_reaction (created_at)`. The statement stays a single round trip.

**Acceptance criteria**

1. A forward returns its sender to the author, to another sender, to a recipient, to a person with an offer and to an admitted member. The recipient's id appears in no returned row unless that person caused another event.
2. A reader who can open the Request but is not a chain participant gets no row for its forwards or offers. The test includes a reader for whom `beacon_can_read_involvement` returns true.
3. A table test compares the SQL chain rule with `BeaconForwardGraphCase` for each viewer role: the viewer gets forward events exactly when the graph gives them every live edge.
4. A cancelled forward gives no row. A forward with `recipient_rejected` set gives the same row as before the rejection.
5. An active offer returns the helper. Withdrawn, declined and removed offers and offers with coordination `response_type = 4` give no row to anyone, the author included.
6. Editing the text of an old offer creates no new event.
7. A General message and a reaction return their authors to an admitted member, the author and a steward. A content reader without admission gets neither. After the viewer's removal from the chat they get neither.
8. A message in a Questions thread, a system message, a membership line and a reaction on any of them give no row.
9. A blocked person's message, reaction, offer and forward give no row, in both block directions.
10. The statement counter still records one statement with all six sources present.
11. After migrating a fresh database, the reaction index exists.

**Files.** Changed: `lib/data/repository/constellation_activity_repository.dart`, `lib/data/database/migration/_migrations.dart`. New: one migration file.

```
alloy_test_cmd: scripts/run_tests.sh server-files test/data/repository/constellation_activity_repository_pg_test.dart test/data/repository/constellation_activity_privacy_pg_test.dart
```

New test: `constellation_activity_privacy_pg_test.dart`.

---

### AE03 Server: `constellationActivity` query

**Complexity:** medium. **Depends on:** AE02.

**Description.** Add `ConstellationActivityCase` and the V2 query of section 3.2. The viewer comes from the JWT only. Clean the id list, enforce the 400-id cap as `query_constellation_field_requests.dart` does, clamp `sinceSeconds` to 1..86400, and map the result. Register the query and its types.

**Acceptance criteria**

1. A signed-in call passes the JWT subject as viewer, whatever the arguments contain. A call without credentials is rejected before the port is called.
2. 401 distinct ids are rejected with `ArgumentError`; 400 are accepted. Duplicates and blanks do not reach the port.
3. `sinceSeconds` of 0, -5 and 100000 reach the port as 1, 1 and 86400 seconds before the server time.
4. A Postgres test sends the GraphQL document through the real schema and gets `asOf` and one event with `personId`, `beaconId` and `at` as UTC ISO strings.
5. A schema test asserts that the event type has exactly those three fields and the result type exactly `asOf` and `events`.

**Files.** New: `lib/domain/use_case/constellation_activity_case.dart`, `lib/api/controllers/graphql/query/query_constellation_activity.dart`. Changed: `_queries_all.dart`, `custom_types.dart`, `mappers/constellation_gql_maps.dart`, `lib/api/root_router.dart`, `test/support/test_dependency_graph_expectations.dart`.

```
alloy_test_cmd: scripts/run_tests.sh server-files test/api/controllers/graphql/query_constellation_activity_test.dart test/api/controllers/graphql/constellation_activity_graphql_pg_test.dart test/app/test_dependency_graph_pg_test.dart
```

New tests: the two GraphQL files.

---

### AE04 Client: activity port, repository and case

**Complexity:** medium. **Depends on:** AE03.

**Description.** Add the client read: schema fields, a `ConstellationActivityFetch` operation, port, repository, mock and `ConstellationActivityCase`. Follow the mutual-trust read. The entity holds person id, object id and age (`asOf` minus `at`), so the device clock is never compared with the server clock. Route the operation to Tentura V2. The read is not cached. Add the MCP coverage row of section 3.6 with its report totals and refresh the frozen digest in `docs/plans/statement-search/baselines.json`.

**Acceptance criteria**

1. `isTenturaDirectOperation('ConstellationActivityFetch')` is true.
2. A test feeds a JSON transport response through the real client and repository and gets entities with the correct ids and ages.
3. An event with an unparsable time or a missing id is skipped and the others are kept. An age below zero becomes zero.
4. A transport failure reaches the case's caller as an error and leaves no cached result.
5. An empty id list makes no request.
6. The coverage inventory test and the statement inventory test pass, and the row has `status: excluded`, `exclusion: internal/dev`, an empty `tools` list and the reason from section 3.6.

**Files.** New: port, entity, repository, mock, case and `.graphql` file in `features/constellation`. Changed: `lib/data/gql/schema.graphql`, `lib/data/service/remote_api_client/build_client.dart`, `test/architecture/use_case_constructor_dependencies_test.dart`, `docs/plans/mcp-coverage.json`, `docs/plans/mcp-coverage.md`, `docs/plans/statement-search/baselines.json`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/constellation_activity_repository_test.dart test/data/service/remote_api_client/direct_operation_routing_test.dart test/architecture/use_case_constructor_dependencies_test.dart test/architecture/use_case_dependency_wiring_test.dart && scripts/run_tests.sh server-files test/agent/mcp/mcp_coverage_inventory_test.dart test/statement_search/a01_inventory_test.dart
```

New test: `constellation_activity_repository_test.dart`.

---

### AE05 Setting "Show activity on the Field", on by default

**Complexity:** medium. **Depends on:** none.

**Description.** Add a device-local boolean to `SettingsRepositoryPort`, its repository, mock and `SettingsCubit`, loaded with the other settings at start. A missing value means on: use the `getIsIntroEnabled` pattern, not `_readDeviceFlag`. Add one row to the App section of Settings: `TenturaMenuTile` with a `Switch`.

- EN: "Show activity on the Field" / "Brief impulses show when people act on requests and posts you can see."
- RU: «Показывать активность на Поле» / «Короткие импульсы показывают, когда люди что-то делают с запросами и постами, которые вам видны.»

**Acceptance criteria**

1. With empty storage the cubit state is on.
2. Switching off stores the value; a new repository over the same storage reads off. Switching on again reads on.
3. If storage fails while writing, the switch returns to its previous value and the user sees the message used by the other settings.
4. A widget test finds the row in the App section in EN and RU, toggles it by tapping the row and by tapping the switch, and sees the state change once per tap.
5. At 375 px width with text scale 2.0 in RU the row has no overflow.
6. The switch exposes its label and on/off state to semantics as one node.

**Files.** Changed: `lib/features/settings/` (port, repository, cubit, state, screen), `lib/data/repository/mock/client_repository_mocks.dart`, `l10n/app_en.arb`, `l10n/app_ru.arb`. New: a tile widget only if the screen file already splits tiles that way.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/settings/field_activity_setting_test.dart test/features/settings/settings_cubit_locale_test.dart test/features/settings/settings_screen_routing_mute_presence_test.dart
```

New test: `field_activity_setting_test.dart`.

---

### AE06 Live and replay planner

**Complexity:** medium. **Depends on:** none.

**Description.** Add a pure Dart planner under `features/constellation/domain/`. Input: events (person id, object id, age) and a pacing configuration. Output: planned starts in seconds. Two configurations, with the numbers of Appendix B.

- Live is incremental: it keeps the starts of the last minute, so a new poll cannot break the limits. Each event starts 50 s after it happened. An event that would break a limit is moved later by at most 10 s, otherwise dropped.
- Replay takes one list and maps the covered time to 25 s. 34 % of the mapping follows clock time and 66 % the order of events, so quiet nights are short. The mapping also gives the clock time for a replay position.

No Flutter imports, no timers and no wall clock.

**Acceptance criteria**

1. 50 events of one pair within a minute give one live start.
2. For a generated busy hour (fixed seed) fed in 45 s polls, every 60 s window has at most 6 starts, any two starts are at least 2.5 s apart, one pair repeats after 60 s or more, one object after 6 s or more, and at most 2 impulses overlap.
3. Starts of three isolated events keep their original spacing within 0.1 s.
4. The same event returned by two polls is planned once.
5. After `dropPending`, nothing planned earlier is returned.
6. A replay of a generated day has every start between 0 and 25 s minus one impulse length, at most 90 starts, at most 6 overlapping, and at least 2.2 s between starts of one pair.
7. The replay clock is non-decreasing, begins at the oldest event and ends at the newest one.
8. Zero events, one event and events with equal times do not throw.
9. A replay plan contains the viewer's own events; the live planner drops events of the given viewer id.

**Files.** New: `domain/activity/constellation_activity_pacing.dart`, `constellation_activity_planner.dart`, `constellation_activity_replay_map.dart`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/domain/constellation_activity_planner_test.dart test/features/constellation/domain/constellation_activity_replay_map_test.dart
```

Both tests are new.

---

### AE07 Impulse routes and contact points

**Complexity:** complex. **Depends on:** none.

**Description.** Add a pure geometry file under `features/constellation/ui/util/`. Input: source body, target shape, the other bodies, name plates, whether an edge between the pair is drawn, whether the target is selected, and whether the source has an online halo. Output: a sampled path with cumulative length, departure and arrival points, the target outline as a function of angle, and the lit centre of the outline. Rules and scores are in Appendix C; a selected target and a name plate over the contact are described there and in section 4.5. The target shape is an interface with a circle and a rounded rectangle; AE10 plugs in the Field's real shapes. Use `constellationPresenceHaloGeometry` and `constellationNodeRingGeometry` for halo and ring sizes. No painting.

**Acceptance criteria**

1. With no obstacles the route is the gentle default curve. With an existing edge it is the straight line between the bodies, even when a name plate or body lies on it.
2. With a plate on one side, the chosen curve is on the other side.
3. With a body on the default curve and a plate on the alternative, the route passes under the plate, not through the body.
4. Every sample is finite, and the path length is at most 1.6 times the straight distance on 200 generated layouts (fixed seed) with bodies at least 60 px apart.
5. The path starts outside the source body, or outside its halo when online, and ends on the target outline. For a selected target it ends on the selection ring.
6. When the arrival point is under the target's name plate, the lit centre is on the nearest visible side plus 10 degrees. Otherwise it is at the arrival angle.
7. `outlinePoint` returns points on the outline for a circle and for a rounded rectangle at 0, 45, 90 and 180 degrees within 0.5 px.
8. Translating a route by an offset moves every sample by that offset and does not choose again.
9. Overlapping or coincident bodies return no route instead of throwing.

**Files.** New: `ui/util/constellation_activity_geometry.dart`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/ui/util/constellation_activity_geometry_test.dart
```

New test.

---

### AE08 Impulse timeline

**Complexity:** medium. **Depends on:** AE06, AE07.

**Description.** Add `ConstellationActivityTimeline`, a `ChangeNotifier` that turns planned starts into active impulses at a given time. It owns no ticker and no clock: the caller passes the frame time to `tick`. It computes each impulse's phases from Appendix A (sender flash, travel, point, outline, fibre), holds the chosen route, and answers `isAnimating` and `nextStart`. It handles quiet, unread pulses, route translation and removal of finished impulses. It notifies only when something visible changed.

**Acceptance criteria**

1. An impulse of 100 px and one of 2000 px have travel times of 0.75 s and 1.10 s, and both are gone 1.66 to 2.01 s after their start.
2. After the last impulse ends, `isAnimating` is false, and further ticks send no notification.
3. With a start planned in 10 s, `isAnimating` is false and `nextStart` returns that time.
4. `setQuiet(true)` brings active impulses to zero strength within 0.18 s. Starts due while quiet are dropped, and none appears after `setQuiet(false)`.
5. A start found more than 1.5 s late, for example after a stalled frame, is skipped.
6. When the unread pulse of the target began before arrival, the outline strength stays zero. When it begins during the outline, the strength is zero 0.18 s later.
7. Three arrivals at one object give one outline whose strength at each angle is the maximum of the three.
8. `translate` moves active routes by the offset and keeps their phase.
9. `clear` removes active and planned impulses at once and sends one notification.

**Files.** New: `ui/util/constellation_activity_timeline.dart`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/ui/util/constellation_activity_timeline_test.dart
```

New test.

---

### AE09 Look, mesh and painter for both themes

**Complexity:** complex. **Depends on:** AE07, AE08.

**Description.** Add the light glow colour `#2A9BE0` as a named value in the design system and expose it through `TenturaFieldColors`. Every other colour is computed from existing tokens. Add a look object for the light and dark themes with the numbers of Appendix A, a mesh builder that writes all impulses into one `drawVertices` call, and a `CustomPainter` that repaints on the timeline. Dark needs one more call for the rim: rim in normal blending first, then light in `BlendMode.plus`. Reuse buffers between frames.

**Acceptance criteria**

1. In the light theme the field colours give `#2A9BE0` for the activity glow; the palette tests accept the token; copy and lerp of the extension include it.
2. The look built from the light theme gives `#001E30` for the point, `#EFF3F8` for the rim and `#004162` for the fibre; the dark theme gives `#0E1216` for the rim and an ink halfway between `graphEdgePath` and `brand`.
3. A pixel test at mid-travel finds the point colour at the head, the fibre colour behind it and the untouched background 12 px ahead, in both themes.
4. After the last impulse ends the painted image equals the background.
5. A recording canvas counts one `drawVertices` call in light and two in dark, with one impulse and with six.
6. The outline covers the contact side, and the side opposite the contact equals the background.
7. A path under a name plate fades out there: samples under the plate equal the background.
8. A tick with no active impulse causes no paint call.

**Files.** New: `ui/widget/constellation_activity_look.dart`, `constellation_activity_mesh.dart`, `constellation_activity_painter.dart`. Changed: `lib/design_system/tentura_colors.dart`, `lib/design_system/tentura_field_colors.dart`, `docs/tentura-design-system.md`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/ui/widget/constellation_activity_painter_test.dart test/features/constellation/ui/widget/constellation_activity_look_test.dart test/design_system/tentura_field_colors_test.dart test/design_system/tentura_color_palette_test.dart
```

New tests: the two activity files. Pixel checks render to an image inside the test and compare single colours; no golden files.

---

### AE10 Activity on the halo layer's ticker

**Complexity:** complex. **Depends on:** AE09, `tentura-0yej6.2`, `tentura-0yej6.3`, `tentura-0yej6.7`.

**Description.** Let `ConstellationPresenceHaloLayer` take an optional activity timeline. Its existing controller also runs while the timeline animates and passes the frame time to it. Paint activity in a second `CustomPaint` with its own `RepaintBoundary`, above the halos. In `constellation_viewport_overlay.dart`, build the layer when a timeline exists even without a presence cubit, and connect the Field data: bodies, name plates, selected id, dimmed ids, drawn edges between the pair in either direction (pending-offer edges included), online ids, the real Request and Post shapes, and the unread pulse start from `ConstellationFieldUnreadGlowLayer`. A planned start whose pair is not drawable is dropped. Every camera change, node drag and layout transition makes the timeline quiet; while an impulse fades, a pan translates its route. Use one `WakeUpPort` handle for the next start.

**Acceptance criteria**

1. With nobody online, no pending link and an empty timeline, no ticker runs and `pumpAndSettle` completes. The same is true after an impulse ends.
2. With nobody online, an impulse starts the layer's ticker and is painted. Only one ticker exists in the subtree while halos, pending link and activity animate together.
3. While an impulse runs, build counters on the graph body, the label layer and the halo layer's parent stay unchanged, and the edge picture layers are the same objects.
4. With a planned start 10 s away and nothing else animating, no frame is scheduled until then.
5. With reduced motion or `TickerMode` off, no activity is painted and no ticker or timer is active.
6. A start is dropped when the person or the object is off the map, off screen, in a collapsed cluster or dimmed.
7. A pan, a zoom, a node drag and a layout transition each make activity disappear within 0.18 s. In the first frame after a 40 px pan the point has moved by 40 px on the same route.
8. With a drawn pending-offer edge the impulse lies on that edge. Without a drawn edge it uses a free route.
9. The outline follows the Request shape and the Post shape: sample points at four angles lie outside the shape by 2.5 to 6 px.
10. Pointer events reach the nodes beneath the layer.
11. The existing halo and pending-link tests pass unchanged.

**Files.** Changed: `ui/widget/constellation_presence_halo_layer.dart`, `constellation_viewport_overlay.dart`, `constellation_field_unread_glow_layer.dart`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/ui/widget/constellation_activity_layer_test.dart test/features/constellation/constellation_presence_test.dart test/features/constellation/constellation_edge_repaint_discipline_test.dart test/features/constellation/constellation_field_unread_glow_highlight_test.dart
```

New test: `constellation_activity_layer_test.dart`.

---

### AE11 Live activity while the Field is open

**Complexity:** complex. **Depends on:** AE04, AE05, AE10.

**Description.** Add `ConstellationActivityCubit`, provided in `ConstellationScreen` next to the presence cubit. It polls through `ConstellationActivityCase` under the conditions of section 4.4, sends the ids of non-muted Requests and Posts that are on the map, feeds the live planner and hands starts to the timeline. Use `ClockPort` and `WakeUpPort`. Take visibility from the store's `visibilityChanges` and from `_syncVisibility`, as the presence cubit does. Make the timeline quiet for Arranging, composer, tag view, forward-tree overlay, and an open sheet, dialog or focused text field. Muted means `viewerMuted` from `tentura-0yej6.2` or a mute made in this session.

**Acceptance criteria**

1. With a fake clock, a visible Field reads once at start and then once per 45 s. A slow response never causes a second request at the same time.
2. Each of these stops polling and clears the timeline: setting off, hidden tab, another Home tab, a route above Home, list mode, reduced motion. A response that arrives afterwards starts nothing. When the condition ends, one read starts at once.
3. Every live read has `sinceSeconds` 60. After two failed polls the next one is sent on schedule, no error is shown, and events older than 60 s start nothing.
4. Muted Requests are not in the request variables. Muting one while impulses are planned drops its planned starts.
5. The viewer's own events start nothing.
6. With more than 400 objects on the map, exactly 400 ids are sent, those on screen first, and the same map gives the same ids.
7. A widget test on the real path sends a transport response through the repository, case and cubit, advances the clock, and finds an impulse painted between the right person and Request.
8. Opening a sheet and focusing the search field each make activity quiet; after closing, missed impulses do not appear.
9. The cubit's state does not change during live activity: a listener receives no emission for a poll with events.
10. Changing the account clears seen events, planned starts and the timeline.
11. Closing the screen cancels the timer and the subscriptions.

**Files.** New: `ui/bloc/constellation_activity_cubit.dart` and its state. Changed: `ui/screen/constellation_screen.dart`, `ui/widget/constellation_body.dart`, `constellation_viewport_overlay.dart`, `domain/use_case/constellation_activity_case.dart`, `domain/use_case/constellation_field_store_case.dart` (read access to session mutes).

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/constellation_activity_cubit_test.dart test/features/constellation/constellation_screen_activity_test.dart test/features/constellation/constellation_screen_presence_test.dart test/features/constellation/constellation_field_store_case_test.dart test/architecture/constellation_ui_use_case_boundary_test.dart
```

New tests: `constellation_activity_cubit_test.dart`, `constellation_screen_activity_test.dart`.

---

### AE12 Replay the last 24 hours

**Complexity:** complex. **Depends on:** AE11.

**Description.** Add "Replay last 24 h" to `_ConstellationOverflowAction`, for the compact and the wide bar. A tap reads 24 h once, pauses live polling, plans the replay and plays it. The viewer's own actions are included. A strip in the map chrome, in the slot of `ConstellationForwardTreeOverlayBar` and built like it, shows the clock time being replayed, a thin progress bar and a Stop button. The strip updates its text at most four times a second and does not rebuild the map. Panning, zooming, arranging, selecting another view or leaving the Field stops the replay. Live polling then starts afresh.

The item works when the setting is off: the user asked for it explicitly. Under reduced motion it is disabled.

| Place | EN | RU |
|---|---|---|
| Menu | Replay last 24 h | Повторить последние 24 часа |
| Strip | Activity at {time} | Активность в {time} |
| Stop | Stop replay | Остановить повтор |
| Empty | No visible activity in the last 24 hours. | За последние 24 часа видимой активности не было. |
| Error | Couldn't load activity. Try again. | Не удалось загрузить активность. Попробуйте ещё раз. |
| Reduced motion | Unavailable while reduced motion is on. | Недоступно, пока включено уменьшение движения. |

**Acceptance criteria**

1. The item is in the overflow menu at 375 px and at 1280 px, in map mode only. There is no replay control on the map before a replay starts.
2. A tap sends one request with `sinceSeconds` 86400. A second tap while loading or playing sends none.
3. The replay ends 25 s after it starts; the strip disappears and no ticker remains.
4. An own action in the response is drawn in the replay.
5. Stop, pan, zoom, Arranging, leaving the tab and a covering route each end the replay within 0.18 s and remove the strip. Returning to the Field does not resume it.
6. No live poll is sent during a replay. One live read follows it if the setting is on, none if it is off.
7. An empty response shows the empty message, a failure shows the error message, and neither shows the strip.
8. Under reduced motion the item is disabled and shows its explanation.
9. The time in the strip never goes back and is formatted for the locale. A build counter on the graph body does not change during the replay.
10. At 375 px, RU, text scale 2.0, the strip has no overflow and Stop is at least 48 px high. Stop has a semantic label, and the changing time is not announced as a live region.

**Files.** New: `ui/widget/constellation_activity_replay_bar.dart`. Changed: `ui/widget/constellation_app_bar.dart`, `constellation_body.dart`, `ui/bloc/constellation_activity_cubit.dart` and its state, `l10n/app_en.arb`, `l10n/app_ru.arb`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/constellation/constellation_activity_replay_test.dart test/features/constellation/constellation_activity_cubit_test.dart test/features/constellation/constellation_app_bar_test.dart
```

New test: `constellation_activity_replay_test.dart`.

---

### AE13 Legend and Field documentation

**Complexity:** medium. **Depends on:** AE12.

**Description.** Add one row to the Field legend with a still sample drawn by the AE09 painter at mid-travel. EN: "Someone acted on this request or post". RU: «Кто-то что-то сделал с этим запросом или постом». The row is hidden when the setting is off or reduced motion is on. Document the feature in `docs/features/constellation.md`: what is shown, who may see which event (section 3.3), pacing, quiet rules, setting and replay. Extend the privacy rule "No third-party participation statements" there: previews and discovery payloads are unchanged, and activity follows the rules of section 3.3. Add the new widget to `docs/client-ui-inventory.md`.

**Acceptance criteria**

1. The Field legend shows the row in EN and RU, and the graph legend outside the Field does not.
2. The sample paints with the activity painter in light and dark, and no ticker runs.
3. With the setting off, or under reduced motion, the row is absent.
4. At 375 px, RU, text scale 2.0, the legend has no overflow.

**Files.** Changed: `lib/features/graph/ui/widget/graph_legend_content.dart`, `l10n/app_en.arb`, `l10n/app_ru.arb`, `docs/features/constellation.md`, `docs/client-ui-inventory.md`.

```
alloy_test_cmd: scripts/run_tests.sh client-files test/features/graph/ui/widget/graph_legend_content_test.dart
```

## 6a. Owner decisions to confirm

The beads are written with these defaults. A different answer changes only the bead named.

1. **Admission is visible to every reader of the Request** (AE01). The member lines of the Field already show such readers who is inside, but activity adds the moment. `docs/features/constellation.md` also says that discovery makes no statements about other people's participation. The stricter choice moves admission to chain participants.
2. **Muted Requests stay silent, in the replay too** (AE11, AE12).

## 7. Order and file conflicts

One lane, linear: AE01 to AE13. If `tentura-0yej6` is late, AE01 to AE09 still land safely: nothing calls the new code, except that AE05 shows a switch that does nothing yet. If the wait would span a release, move AE05 after AE10.

| Area | Beads | Possible conflict |
|---|---|---|
| `packages/server` | AE01-AE03 | MCP beads touch `custom_types.dart` and `root_router.dart`; the migration number may need renumbering at landing |
| Coverage manifest | AE04 | Every MCP bead edits it. Recompute totals and digest after a merge |
| Settings, ARB | AE05, AE12, AE13 | ARB files merge as a JSON union |
| New Field files only | AE06-AE08 | none |
| Design system | AE09 | theme-token beads |
| Halo layer, overlay, screen | AE10-AE12 | `tentura-0yej6.2`, `.3`, `.5`, `.7`. Do not run at the same time |

## 8. Checks outside bead gates

These need a browser, a clock or a real device. They run once before the push that contains AE12.

1. **Web integration** (`scripts/run_client_integration_web_local.sh`), with two real accounts: a message by one starts an impulse for the other 50 to 65 s later. Switching the browser tab away stops requests. A pan by touch stops a replay.
2. **Frame cost** on the shipped wasm build, desktop and phone size: a replay with six impulses adds at most 1 ms script time per frame at the median, compared with the same build with the setting off. The harness measured 0.3 to 0.8 ms.
3. **Idle cost:** with the setting on and no events, zero frames in 30 s.
4. **Query plan** on the local performance databases: `EXPLAIN (ANALYZE, BUFFERS)` for 150 objects, for 60 s and for 24 h. No sequential scan of messages, reactions or activity events. Record both times. Measure on the local host, not on dev.
5. **Motion by eye:** the design author judged stills only. Watch five minutes of a normal hour and one replay in both themes.

**One QA ticket** for the block after landing: 375x667 and desktop, light and dark, EN and RU, setting off and on, reduced motion, replay, a blocked person, a declined offer.

## 9. Risks

| Risk | Answer |
|---|---|
| The endpoint becomes a side channel | Tiers per event, no type, no recipient, silent absence. AE02 has a test per rule. |
| A viewer guesses "offer" from the timing of an impulse | Only chain participants, who can already see offers and forwards on the Request, get those events. |
| Visibility reads load MeritRank on every poll | Person visibility is evaluated only when an allowed event exists (AE01, criterion 8). |
| The effect becomes irritating | At most 6 a minute, one per pair a minute, quiet while the user works, one switch. Do not raise the limits for demos; the replay is for demos. |
| The halo layer changes under 0yej6 | AE10 waits for it and keeps its tests unchanged. |
| Dense phone maps | Some names cannot be avoided. The impulse fades under the plate, and the outline shows the event. |

**Not in scope:** sounds, counters, a lasting trace, colour or shape by event type, push delivery of events, server-side storage of the setting, and slowing down a pair that keeps firing. The last one was recommended by the design review; add it if real use shows the need.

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
| Length | continuous, 50 to 60 s behind | 25 s |
| Same pair | 60 s | 2.2 s |
| Same object | 6 s | 0.5 s |
| Any two starts | 2.5 s | 0.2 s |
| Starts | 6 per minute | 90 in total |
| At once | 2 | 6 |
| Impulse length used for "at once" | 2.1 s | 2.1 s |

## Appendix C. Route scoring

A free route is one quadratic Bézier curve between the two centres, cut at the bodies.

- Bow: `bow = clamp(0.16 × distance, 8, 64)` px. Candidates have a side factor of ±1, ±0.5, ±1.8 or ±2.6 and a control point at 0.5, 0.25 or 0.75 of the way. The control point lies `2 × bow × side` off the straight line. The first candidate, side +1 at 0.5, is the default; a later one wins only with a lower cost.
- Bodies: at 21 steps (2/24 to 22/24 of the curve), each other body closer than its radius + 6 px costs 4.
- Name plates, grown by 6 px: at 47 steps (1/48 to 47/48), each plate over the sample costs 0.5, or 1.5 when the step is past 0.66. Samples inside either end body are skipped.
- Bend: 0.8 × |side|. Off-centre control point: 2 × |position - 0.5|. Middle of the curve closer than 8 px to the viewport edge: 20.
- Over equal length, a body therefore costs 4 times as much as a plate, and 1.3 times in the last third.
- The path starts and ends 3 px outside the bodies. It fades to zero within 5 px of another body and within 3 px of a name plate.
- An existing edge is used as drawn and is never scored.
- The lit centre of the outline searches both ways in 5 degree steps, up to 150 degrees, for an angle that no plate covers, and then goes 10 degrees further.

The prototype source is in the design evidence folder, outside the repository. It is not code to copy as is: it scores the route again on each frame and contains rejected variants and a demo clock. The appendices are meant to be enough without it.
