# Communities («Сообщества») — design and work plan

**Status:** rev 4, 2026-12-22 (rev 4 adds the community disclaimer, O16). Owner decisions O1–O16 are binding. The owner also approved P1, P3, P4, P5, P6, P11, P16 and P21 (marked ✔ in §2.2). The other defaults were shown to the owner but not confirmed one by one; an objection to any of them changes the units named in §6.
**Base:** main `7c0bb23ba`. File and migration references were read on that commit.
**Related:** [ADR 0008](../adr/0008-beacon-visibility-and-invite-sharing.md) (visibility), [beacon-visibility-matrix.md](../beacon-visibility-matrix.md), [people-tags-plan.md](people-tags-plan.md), [post-ttl-design.md](post-ttl-design.md), [features/constellation.md](../features/constellation.md).

Path shorthand: `S/` = `packages/server/lib`, `C/` = `packages/client/lib`.

## 1. What we build

A **community** is a named group with an emoji. Its members can see each other regardless of MeritRank. Each member gets one community object on their Field. Tapping it opens the community: people, Requests and Posts, including those published to that community (a small feed). People reachable only through a community never appear on the Field by themselves.

A Tentura **superadmin** creates communities and appoints their admins. A community admin invites and removes members and decides who sees the community badge.

### 1.1 Vocabulary

| Layer | Name |
|---|---|
| User-facing | **Community** / «Сообщество» |
| Code, DB, API | `community` |

- «Tag» stays reserved for private people tags and capability tags.
- `forwardCandidateMemberSinceShort` («В сообществе с {date}») means Tentura as a whole today. It becomes «В Тентуре с {date}».
- Epic `tentura-6jzj3` ("Invite-led community onboarding") uses the word informally and does not build this entity.

## 2. Decisions

### 2.1 Owner decisions (2026-12-22)

| # | Decision |
|---|---|
| O1 | The feature is called «Сообщество». |
| O2 | Only a community admin brings people in. Only a Tentura superadmin grants community admin status. The admin sets the name and emoji. |
| O3 | Joining always needs the person's own consent. |
| O4 | Membership opens members' **discoverable Requests** to each other, on top of profiles and forwarding. |
| O5 | A person may be in several communities. Visibility is not transitive: a shared member does not connect two communities. |
| O6 | There is no limit on community size. |
| O7 | Someone reachable **only** through a community is not shown on the Field or in its list. |
| O8 | Members have a **community object** on the Field that looks like a tag magnet. A tap opens the list of people, Requests and Posts. It attracts nobody. It cannot be removed, only moved. |
| O9 | The community tag (object, filter chip) is visible to members only. The badge (emoji and name) on a profile follows a visibility setting chosen by the admin. No badge on Field nodes. |
| O10 | Sending is by name only, never to everyone, and to at most 50 community-only people. The limit is the total per sender per Request. |
| O11 | Joining creates no trust with anyone, the admin included. |
| O12 | A **community Post** exists: it sits in the community list and sends no notifications. |
| O13 | The object glows when there is something new since the last opening. The glow can be turned off per community. |
| O14 | Blocks override membership. MeritRank is neither read nor written by membership. |
| O15 | A **community Request** exists, on the same scheme as the community Post: it sits in the community list and sends no notifications. |
| O16 | A community has its own **disclaimer**. A person joining must accept it. |

### 2.2 Defaults

✔ = approved by the owner on 2026-12-22, as binding as §2.1.

| # | Topic | Default |
|---|---|---|
| P1 ✔ | Community Post audience | Either people or **one** community, never both. A Request differs, see P16. |
| P2 | Forwarding a community Post | Always off. Otherwise its content leaves the community. |
| P3 ✔ | Reading and joining | Any member opens the Post and reads its Chat without joining. The first message, reaction or poll vote makes them a participant. |
| P4 ✔ | Notifications in a community Post | Publication notifies nobody. The author is told about replies as in any Post. A person who joined by writing hears only about replies to them and mentions, unless they turn on everything. |
| P5 ✔ | Lifetime | The normal Post lifetime, at most 72 hours. Then it leaves the list, and participants keep the read-only archive. |
| P6 ✔ | Moderation | An admin can take a community Post or community Request out of the community. The author is told. The item stays with its author and participants. An admin cannot hide a Request that is listed only because it is discoverable: it was not published to the community. The remedy there is removing the member. |
| P7 | What the list holds | Requests: active ones by current members that are either published to this community (marked and listed first) or discoverable. Posts: community Posts of this community only. Something a member sent the viewer privately is **not** mixed in. Every member therefore sees the same list, minus blocks. |
| P8 | Several admins | Allowed. All are appointed by a superadmin. A community may be without an admin: it keeps working but accepts nobody new. |
| P9 | Badge setting | `members` or `everyone who can see the person`. Closing is immediate. Opening shows a member's badge to outsiders only after that member agrees. |
| P10 | Renaming | Every rename is logged and gives members a quiet Activity entry, because an open badge puts the new name on their profiles. |
| P11 ✔ | Join link | Reusable, with an expiry and revoke. Redeeming it creates an **application** the admin accepts. A personal invitation from the admin needs only the person's consent. |
| P12 | Newcomers without an account | The community link can also create an account. It creates no trust (O11). |
| P13 | Online status | Membership alone does not reveal it. |
| P14 | Rate limit | 5 open community Posts and 5 open community Requests per author per community. |
| P15 | Superadmin status | Granted by a server command only, never in the app. It gives no access to anyone's content. |
| P16 ✔ | Community Request audience | One community, **plus** the usual ways: named recipients and "discoverable" stay independent choices. A Request looks for help, so the community is one more channel, not a closed room. Not discoverable + community = only the community and named recipients. |
| P17 | Adding later | The author may publish an already open Request to a community, or take it back. Taking it back keeps helpers and people already involved. |
| P18 | Forwarding a community Request | Follows the author's normal forwarding setting. An outside recipient does not learn the community's name. |
| P19 | Lifetime and derived Requests | Listed until the Request is closed or cancelled. Child Requests, forks and buds do **not** inherit the community. |
| P20 | Disclaimer text | Written by a community admin, plain text, up to 2,000 characters, shown as «Условия сообщества» / "Community terms". Required before the community can accept its first member. |
| P21 ✔ | Changed disclaimer | Every edit is a new version. People joining accept the current one. Existing members stay members and see «Условия изменились» on the community screen with an «Принимаю» action. Not accepting does not remove anyone. |

## 3. Rules

### 3.1 Two kinds of reach

Today `person_are_mutually_visible` and `person_visible_peer_ids_tx` decide both rights and Field population. We **do not change them**. Community reach is an additional predicate added only where §3.2 says so. A place nobody touches therefore keeps ignoring communities, which is the safe failure.

```text
community_reach(a, b) :=
  a <> b
  AND a and b are both current members of some community
  AND NOT block_hides(a, b)
```

Thousands of ids must not enter the `person_visible_peer_ids_tx` memo or `person_visible_set_cache`: both hold a whole array per viewer. `community_reach` is an indexed `EXISTS` self-join on `community_member`.

### 3.2 Where community reach applies

| Surface | Code today | Community reach |
|---|---|---|
| Read a discoverable Request | `beacon_can_read_content`, `beacon_readable_ids`, `beacon_access_reasons` (all m0319) | **Yes.** Reason bit 32 (discovered), so rights equal those of any discovered viewer. |
| Questions on a discoverable Request | `questions_access_levels` (m0299) | **Yes**, it mirrors the discoverability clause. |
| Forward or address a person | `forward_case.dart:664`, `:842` via `personVisiblePeerIds` | **Yes**, with the limit of §3.4. |
| Profile reach text | `person_context_case.dart:49` | **Yes:** «Вы в одном сообществе: {name}». |
| Forward picker | `forward_candidates_sql.dart` | Only through search or a community filter. Never in the default list. |
| Field search | `field_search_reader.dart` | A separate group «В сообществах», opening the profile. |
| Field population, trust edges, trust chain, anchors | `field_population_sql.dart`, `constellation_*` | **No** (O7). |
| Shared phantoms | `shared_phantom_sql.dart` | **No.** |
| Capability evidence, witness windows, bands, telemetry | `capability_*`, `witness_*`, `band_candidate_repository.dart` | **No** (O14). |
| Private tag "off the Field" counts | `people_tags_repository.dart:1056` | **No.** Such people are off the Field. |
| Post budding invites | `post_bud_repository.dart:58`, `:168` | Unchanged. Co-members who wrote are already eligible. |
| Online status | presence watch | **No** (P13). |

### 3.3 Leaving the "community only" state

A person appears on the Field once there is another reason: trust, a shared Request, a live forward (`person_temporary_forward_peers`, m0264), or a manual pin. A private tag alone does not put them there.

Consequence to accept: an author who sends a Request to 50 community people temporarily sees those who hold it on their own Field. This is the existing forward rule, and we keep it.

### 3.4 The limit of 50

- Counted on the server, inside `ForwardCase`, under the existing delivery lock, so that the app, MCP, preapproved shares and retries all pass through it.
- A forward edge records `via_community = true` when, at send time, community reach was the only way to that person.
- At most 50 such edges per `(sender_id, beacon_id)`. Cancelled edges count, otherwise cancel and resend defeats the limit.
- The same rule applies to addressees of an ordinary Post.
- Community surfaces have no "select all" and no "forward to tag".

### 3.5 Community Post

- A `beacon` with `kind = 1` and `community_id`. No parallel entity.
- Readable by a current member while it is open, its author is still a member, it has not been taken out, and there is no block with the author. After that, only the author and participants read it.
- Participants get a new `beacon_participant.role = 7` (community joiner). Role 6 (addressee) cannot be reused: it is revoked when there is no inbound forward edge, and here there never is one.
- `RoomAccessPolicy.canUseRoom` today means "admitted". It splits into read (participant **or** community reader) and write. The first write inserts the role 7 row in the same transaction.
- It is not an audience for others: it places nobody on the Field. The author sees it on their own Field like any own Post.
- Budding works unchanged: participants are the Post's members.
- Passive readers are not in the realtime fan-out. An open screen refreshes on open and on return. Participants get live updates as today.

### 3.6 Community Request

- A `beacon` with `kind = 0` and the same `community_id`. No parallel entity and no new participant role.
- A current member reads it with the rights of a **discovered** viewer: content, Questions, offering help, forwarding if allowed. The discussion opens only on admission, as for any Request. The room read/write split of §3.5 is not needed here.
- Readable through the community while it is in the open family, its author is a member, it has not been taken out, and there is no block with the author. Questions standing outlives closing, as it does for discoverable Requests (m0299).
- Difference from O4: a discoverable Request is open to everyone who can see the author, in every community they share. A community Request is open to one community and to nobody else on the author's Field.
- It does not appear on other members' Field. Once someone is admitted, the shared Request puts both on each other's Field by the existing bond rule.
- Publishing to a community does not count towards the limit of 50.

### 3.7 Joining, leaving, removal

- The consent screen names what opens: profile, **already published discoverable Requests** (their current number is highlighted: «Сейчас их N, станут видны сразу»; hidden when N is 0), the ability to send to each other, and who will see the badge.
- The same screen shows the **community disclaimer** in full, as a separate block signed with the community's name, so it is never taken for Tentura's own terms. An unticked checkbox «Принимаю условия сообщества» must be ticked before «Вступить» works.
- The server enforces it, not only the button: accept and apply calls carry the disclaimer version the person saw. A missing or outdated version is refused, and the client shows the new text. The accepted version and time are stored.
- This holds for every way in: personal invitation, link application, signup by link, MCP. An MCP agent must show the text to its user and may accept only on their explicit yes. For a link the person accepts when applying; if the text changes before the admin confirms, the application stays valid and P21 applies.
- Leaving or removal ends reach at once. What was started stays: help offers, received forwards, room participation, trust. This matches the existing rule that actions outlive later opt-out.
- A removed person needs a new invitation. A link application from them is flagged to the admin.
- Erasing an account removes its membership. If it was the last admin, P8 applies.

### 3.8 Badge privacy

- The server decides, in one function: `community_badges(viewer, subjects[])` returns a community if the viewer is a member of it, or if its badge is open and that subject agreed to that.
- Every place that would name a community goes through it: profile, person panel, forward reasons, Activity, push text, MCP. A person in a hidden community looks to outsiders like a person in none.
- Outsiders never get the member list or the member count.

### 3.9 Names and look-alikes

- Community names are unique, ignoring case.
- The Field object must not reuse the private tag chip as is: a private tag may have the same emoji and name. It gets its own shape in the design system: a **hexagon** with the emoji and a bold name plate (variant A of the U0 mockup). People are circles, Requests are squares, private tags are capsules.

## 4. Data model

Migration numbers are assigned at landing. Never reserve them here.

```text
platform_superadmin   user_id PK, granted_at, granted_note
community             id, name (1..32, unique lower), glyph, badge_visibility (0 members, 1 everyone),
                      created_by, created_at, archived_at
community_member      (community_id, user_id) PK, role (0 member, 1 admin), joined_at,
                      badge_open_consent_at, disclaimer_version, disclaimer_accepted_at,
                      opened_at, glow_muted,
                      x_units, y_units, position_revision
                      INDEX (user_id, community_id)
community_join        id, community_id, user_id, kind (0 invitation, 1 application),
                      status (0 pending, 1 accepted, 2 declined, 3 withdrawn), disclaimer_version, created_by, decided_by, …
                      one pending row per (community_id, user_id)
community_disclaimer  (community_id, version) PK, body (1..2000), created_by, created_at; rows are never edited
community_link        code, community_id, created_by, expires_at, revoked_at
community_event       append-only log: created, renamed, badge changed, disclaimer changed, admin appointed/removed,
                      joined, left, removed, item taken out
beacon                + community_id NULL (kind 0 or 1), + community_removed_at NULL
beacon_forward_edge   + via_community boolean NOT NULL DEFAULT false
```

- The object's position lives on the membership. `constellation_tag_magnet` cannot hold it: its key requires a `person_tag` owned by the viewer (m0268).
- "Something new" is computed: a listed Post or Request by someone else that entered the list after `opened_at` (for P17 this is the time it was added to the community, so `beacon` also carries `community_added_at`). No per-item rows.
- Membership changes do not bump `visibility_trust_generation`, because the cached set does not include communities.

## 5. Client

- **Field object.** Own layer next to `ConstellationTagMagnetLayer`. Tap opens the community. Drag moves. No remove action. No attraction: it is not passed to `attractToTagMagnets`. First placement is automatic, at the edge and clear of nodes.
- **Existing Field modes must know it:** Arrange, undo, "Tidy up", layout snapshots, reset positions, tag view, composer mode, overview zoom. A reset moves it back to its default place and never deletes it.
- **Glow.** The existing under-node glow. One level, no count.
- **Community screen.** Tabs «Люди», «Запросы», «Посты». Each is paged and has search. Two sections with counts: «На вашем Поле», then «Только через сообщество», each by name. Header: name, member count, glow switch, "Leave".
- **Person row** opens the profile, with «Доверять» and «Закрепить на Поле».
- **Filter chip** in the tag row, before private tags, highlights members already on the Field, with an honest caption: «На Поле 14 из 1 200». If nobody is on the Field, it opens the community screen.
- **List view of the Field.** Communities are rows at the top, because the list is the accessible equivalent of the map.
- **Create Post.** The audience choice gets «В сообщество». The «New Post» action on the community screen preselects it.
- **Create Request.** The recipients step gets «Опубликовать в сообществе» next to people and the discoverability switch, with one line saying who will see it. The Request menu offers the same for an open Request (P17). The «New Request» action on the community screen preselects it.
- **Discoverability copy.** `requestDiscoverableOn`, `beaconPublishWithoutSendingDiscoverableHint` and `beaconRoutingBannerDiscoverable` say only people who see you can find it on the Field. They must mention the author's communities when there are any.
- **Empty Field.** A newcomer who joined through a community sees the object and a hint pointing to it.
- **Superadmin screen** in Settings, for superadmins only: create, archive, appoint and remove admins.

Reuse contract: list rows, tabs, search field, empty states, sheets and dialogs come from the role table in `docs/tentura-design-system.md`. The only expected new visual component is the Field object.

## 6. Work units

Server units come first, and client units start once their API is on dev. Everything sits behind `kCommunitiesEnabled` until R1. Every read and write gets its MCP row in the same unit, because parity is a CI gate.

| Unit | Content | Key tests |
|---|---|---|
| **U0** manual | Mockup: Field object (light, dark, 375×667), community screen, consent screen, badge | **Approved by the owner 2026-12-22:** https://claude.ai/artifact/84GyeX28a2YUQNchPx8tud. Not drawn yet: superadmin screen, Post audience choice, Field list view |
| **S1** | ADR 0008 amendment, glossary, terminology rule, visibility matrix | terminology check |
| **S2** | Schema: superadmin, community, member, join, link, event; server command for superadmin | constraints, erasure cascade |
| **S3** | Superadmin and admin use cases: create, rename, archive, appoint, badge setting, disclaimer versions | outsider, member and admin each refused where needed; log rows |
| **S4** | Joining: invitation, link, application, consent, disclaimer acceptance, leave, remove; signup by link | missing or outdated disclaimer version refused on every way in; no `vote_user` or trust rows are written; blocked pair; replay |
| **S5** | `community_reach` in the read wall and Questions | set equality of `beacon_can_read_content` and `beacon_readable_ids`; not transitive; block wins; leaving closes |
| **S6** | Forwarding by community reach and the limit of 50 | concurrent sends, cancel and resend, MCP, Post addressees |
| **S7** | Badges: `community_badges` and every naming surface | hidden community absent from profile, forward reasons, Activity, push, MCP |
| **S8** | Community Post: publish, read, first write joins, expiry, take out, limits | no receipts on publish; reader without a row; forwarding refused; removed author |
| **S8b** | Community Request: publish, add later, take back, take out, limits; discovered rights by community | no receipts; non-member and other-community member refused; not discoverable stays closed to the author's contacts; no inheritance by child, fork, bud |
| **S9** | Community lists: people, Requests, Posts, search, "something new" | paging with equal keys; blocks; same list for two members |
| **S10** | Field: object data and position, snapshots, search group | Field population unchanged by a 5,000-member community |
| **C1** | Field object: draw, tap, drag, glow, list rows | does not move nodes; no remove action |
| **C2** | Field modes: Arrange, undo, snapshots, tag view, composer | reset restores, never deletes |
| **C3** | Community screen with three tabs | 375×667 RU, 2× text, empty states |
| **C4** | Joining: invitation, link, consent, disclaimer, leave; applications for the admin; «Условия изменились» | consent lists open Requests; button disabled until the box is ticked; long text at 375×667 RU and 2× text |
| **C5** | Post to community: audience choice, reading without joining, take out | first reply joins |
| **C5b** | Request to community: recipients step, Request menu, mark in the list | audience line matches the chosen switches |
| **C6** | Picker and search: community group, named selection, limit message | no "select all"; 51st person refused clearly |
| **C7** | Profile badge, reach text, discoverability copy, filter chip | outsider sees nothing of a hidden community |
| **C8** | Admin screen (with the disclaimer editor) and superadmin screen | role gating |
| **P** | Performance on a perfsynth copy: 1 community of 5,000, viewer in 5 communities | read wall, community lists, Field load before and after; `timing`-tagged |
| **R1** manual | Flag on, version bump, feature doc, QA ticket | full suites, three-user smoke |

Order: U0 and S1 → S2 → S3 → S4 → S5 → S6, S7, S8, S8b → S9 → S10 → client. C1 also waits for the rest of the Field R3 epic (`tentura-99ugy`), which is changing the same files.

## 7. Main risks

1. **A surface leaks a hidden community or misses a rule.** Mitigation: additive predicate, the table in §3.2, one badge function, and a test per row.
2. **The read wall slows down.** Three functions gain a branch. It must come after the cheap branches and before or beside the MeritRank call, and must run only for discoverable Requests or items with a `community_id`. `beacon_readable_ids` needs a set-based form, not a call per row.
3. **Three copies of the access rule drift.** `beacon_can_read_content`, `beacon_readable_ids` and `beacon_access_reasons` must change in one unit with an equality test.
4. **Splitting room read from room write (S8)** touches a check used across the room code. It is the riskiest unit. Give it its own review.
5. **Trust still grows through work.** Members who help each other gain trust and then appear on each other's Field through MeritRank. This is intended.

## 8. Out of scope

Community chat, publishing one item to several communities, sub-communities, admins appointing admins, automatic membership, community statistics, a public directory of communities, community Posts longer than 72 hours, digest notifications.

## 9. Answered questions (owner, 2026-12-22)

| # | Question | Answer |
|---|---|---|
| 1 | Read a community Post without joining; join by the first message, reaction or poll vote; then only replies to you and mentions notify (P3, P4) | Yes |
| 2 | Community Posts live at most 72 hours, like any Post (P5) | Yes |
| 3 | An admin may take someone's Post or Request out of the community; it stays with its author and participants (P6) | Yes |
| 4 | Joining by link always needs the admin's confirmation (P11) | Yes |
| 5 | A community Request may also go to named people and be discoverable; a Post goes either to people or to one community (P1, P16) | Yes |
| 6 | A changed disclaimer does not remove or lock out existing members; they see «Условия изменились» (P21) | Yes |

No open questions. The U0 mockup is approved. Beads are cut: epic `tentura-1ll10` (§10).

## 10. Beads

Epic `tentura-1ll10` (tracking only, never run). These keys are finer than the units in §6 and replace them for execution; where the two differ, the bead text wins. `G0`, `G1` and `R1` are manual gates. `tentura-99ugy.42` is the end of Field R3.

| Key | Bead | Work | After |
|---|---|---|---|
| G0 | `tentura-1ll10.1` | Admission: plan on main, place in the queue | — |
| S01 | `tentura-1ll10.2` | Vocabulary, ADR 0008 amendment and visibility matrix | G0 |
| S02 | `tentura-1ll10.3` | Schema for communities, members, joining, links and log | S01 |
| S03 | `tentura-1ll10.4` | Grant and revoke superadmin by server command | S02 |
| S04 | `tentura-1ll10.5` | Superadmin creates and archives communities and appoints admins | S03 |
| S05 | `tentura-1ll10.6` | Admin settings: name, badge visibility and disclaimer versions | S04 |
| S06 | `tentura-1ll10.7` | Personal invitation, consent, disclaimer, leaving and removal | S05 |
| S07 | `tentura-1ll10.8` | Join link and applications confirmed by an admin | S06 |
| S08 | `tentura-1ll10.9` | Sign up through a community link | S07 |
| S09 | `tentura-1ll10.10` | Community reach and discoverable Requests in the read wall | S06 |
| S10 | `tentura-1ll10.11` | Community reach in Request Questions | S09 |
| S11 | `tentura-1ll10.12` | Forwarding to community members with a limit of 50 | S09 |
| S12 | `tentura-1ll10.13` | Find community members in the forward picker query | S11 |
| S13 | `tentura-1ll10.14` | One server decision about who sees a community badge | S06 |
| S14 | `tentura-1ll10.15` | Reach text and no leaks of a hidden community | S13, S11 |
| S15 | `tentura-1ll10.16` | Separate reading a room from writing in it | S02 |
| S16 | `tentura-1ll10.17` | Publish and read a community Post, join by writing | S15, S09 |
| S17 | `tentura-1ll10.18` | Notifications, lifetime and limits of community Posts | S16 |
| S18 | `tentura-1ll10.19` | Publish a Request to a community | S10, S16 |
| S19 | `tentura-1ll10.20` | An admin takes a Post or Request out of the community | S17, S18 |
| S20 | `tentura-1ll10.21` | Member list with search and paging | S13 |
| S21 | `tentura-1ll10.22` | Request and Post lists of a community | S19 |
| S22 | `tentura-1ll10.23` | My communities with "something new" and the glow switch | S21 |
| S23 | `tentura-1ll10.24` | Community objects and their position in the Field response | S22 |
| S24 | `tentura-1ll10.25` | Community objects in layout snapshots, reset and arrange | S23 |
| S25 | `tentura-1ll10.26` | Community members as a separate group in Field search | S20 |
| S26 | `tentura-1ll10.27` | Measure the read wall, lists and Field at 5,000 members | S21, S23, S20 |
| G1 | `tentura-1ll10.28` | Server half on main, dev and the client lane | S08, S12, S14, S24, S25, S26 |
| C01 | `tentura-1ll10.29` | Client data layer and flag | G1 |
| C02 | `tentura-1ll10.30` | Design-system hexagon for a community | G1 |
| C06 | `tentura-1ll10.31` | Community screen with the People tab | C01, C02 |
| C03 | `tentura-1ll10.32` | Community object on the Field map | C01, C02, C06, tentura-99ugy.42 |
| C04 | `tentura-1ll10.33` | Glow for new items and communities in the Field list view | C03 |
| C05 | `tentura-1ll10.34` | Community objects in Arrange, undo, tag view and composer | C04 |
| C07 | `tentura-1ll10.35` | Requests and Posts tabs of the community | C06 |
| C08 | `tentura-1ll10.36` | Join screen: what opens, community terms, consent | C06 |
| C09 | `tentura-1ll10.37` | Invite by name, share a link, decide applications | C08 |
| C10 | `tentura-1ll10.38` | Changed terms and leaving | C08 |
| C11 | `tentura-1ll10.39` | Create a Post for a community | C07 |
| C12 | `tentura-1ll10.40` | Read a community Post without joining | C11 |
| C13 | `tentura-1ll10.41` | Publish a Request to a community | C07 |
| C14 | `tentura-1ll10.42` | Choose community members by name in the forward picker | C01, tentura-99ugy.42 |
| C15 | `tentura-1ll10.43` | Badge and community reach on the profile | C06 |
| C16 | `tentura-1ll10.44` | Copy about who can find a Request, and the empty Field | C03, C08 |
| C17 | `tentura-1ll10.45` | Community chip in the tag row and group in Field search | C04 |
| C18 | `tentura-1ll10.46` | Community management screen for admins | C09 |
| C19 | `tentura-1ll10.47` | Superadmin screen | C18 |
| C20 | `tentura-1ll10.48` | Browser journey with three people | C05, C10, C12, C13, C14, C15, C16, C17, C19 |
| R1 | `tentura-1ll10.49` | Release | C20 |
