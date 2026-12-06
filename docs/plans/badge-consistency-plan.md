# Badge consistency: people's visibility as text, one slot map for badges

Status: draft **rev 3** (2026-12-05). Rev 1 and rev 2 were reviewed by Astra (gpt-6-astra, read-only); every finding was checked against the code and folded in (§9). Client only: no server, no schema, no wire change.

## 0. Problem

The open / closed eye on avatars and the other glyphs that share its corner grew without one rule. Findings from a code read on 2026-12-05:

1. **The eye answers the wrong question in the wrong places.** `TenturaAvatar` paints an open or closed eye (custom font glyph `TenturaIcons.eyeOpen/eyeClosed`) or a «linked dots» mutual-trust mark in the bottom-right corner (`_AvatarBadgePainter`, `packages/client/lib/design_system/components/tentura_avatar.dart`). The closed eye merges three states with different remedies (you → them, them → you, none), ignores the temporary shared-Request bond, and is shown on surfaces where no decision is made.
2. **Reachability is computed in several inconsistent ways.**
   - Trust-only `Profile.isMutuallyVisible`: avatar badge; `PersonForwardScreen` (`person_forward_screen.dart:125,129,279,527`), `PersonForwardState` (`person_forward_state.dart:32`), `PersonForwardCubit.send` (`person_forward_cubit.dart:229`; its `ProfileFetchException` branch at ~113–125 deliberately clears trust, MR and `sharesActiveContext` so a no-longer-readable person is not reachable — that reset stays); lineage suggestions (`forward/domain/use_case/forward_case.dart:249`).
   - Trust OR bond: `ForwardCandidate.isReachable` (`forward_candidate.dart:41`, reads `profile.sharesActiveContext`); `PersonActionPolicy` (`ui/model/person_action_policy.dart`), whose `sharesActiveContext` argument defaults to `false` independently of the profile: the profile page passes `sharedContexts.isNotEmpty` from a separately loaded list (`profile_view_body.dart:73`), the graph / Field panel passes nothing (`graph_person_context_panel.dart`, comment at ~line 445 says the state is «unreachable»).
   - Result: a bond-only co-participant is reachable in the picker, «can see each other» on the profile, closed-eyed on the avatar, and blocked on the «send a Request to this person» screen. The server forwarding gate (`personVisiblePeerIds`, server `forward_case.dart` ~672) includes the bond (ADR 0008 B, `person_bond`).
3. **Two different eyes for one meaning:** custom glyph on the avatar; Material `visibility_outlined` / `visibility_off_outlined` in the profile (`_ProfileVisibilitySection`, `profile_view_body.dart` ~306) and in the graph / Field person panel (`graph_person_context_panel.dart` ~455, tooltip only, no ⓘ sheet).
4. **The same eye glyph means unrelated things elsewhere:** Watching (follow) a Request, hidden on the Field, read / unread in Updates (`updates_feed_tile.dart` ~600), anonymous-forwarders node in the forwards graph (`graph_node_widget.dart` ~153), Field «contact without content» trust disc (`constellation_node_ring_layer.dart`, `ConstellationTrustBadge.contactOnly`).
5. **Corner collisions.**
   - `TenturaAvatar` bottom-right holds the eye / mutual mark, the author star (`ProfileAuthorStarBadge`), `overlayBadge` and the presence dot (`TenturaPresenceDot`). Real overlaps: eye + presence dot on `NetworkPersonCard`; author star + presence dot on the Request People tab (`beacon_people_tab_body.dart`) and `help_offer_tile.dart`. Positions use `right:`.
   - Facepiles (`overlapping_people_avatars.dart`) position faces with `left` (~85) and the dot layer separately (~135): in RTL a dot can sit on the wrong face.
   - Field: a person's pin-state badge (`statusBadge` in `_ConstellationMapNode`, `constellation_body.dart`) sits top-start, the corner of the trust disc. High-contrast unread dots are painted at `body.topRight` (`constellation_field_unread_glow_layer.dart` ~334).
   - `GraphNodeWidget`: hidden-neighbour `TenturaCountBadge` (outer, top/right ~303) and «forwarded on» icon (top/right ~190) share a corner; the anonymous-forwarders count sits bottom-right; recipient marker labels span bottom-centre.
6. **Rating arcs** (`_RatingArcsPainter`) draw the viewer's MR toward a person as a three-step ladder, against «no global reputation score, MR hidden» (`docs/Tentura_current_status_quo.md` §2, §10). `graph_body.dart:674` turns them on for graph nodes, genealogy included.
7. **Dead or misleading API:** `overlayBadge` has no caller outside the wrappers; `withContactBadge` defaults to `withRating`; `_eyeGlyph(bool?)` has an unreachable null branch; the profile hero sets `withContactBadge: true` but the badge is suppressed above 64 px (`kTenturaAvatarBadgeMaxSize`).
8. **Stale docs.** `docs/relationship-states.md` and `docs/beacon-visibility-matrix.md` describe the eye as «bidirectional MeritRank only» and the matrix still says MR/trust never grants read; the current rule (status quo §11, `CONTEXT.md` § Beacon visibility) has per-direction «trust OR MR», the bond, and discoverability reads.

## 1. Owner decisions (2026-12-05)

- **O1** People's visibility (reachability) is shown as **text where an action happens**, not as an icon on avatars.
- **O2** The eye badge and the rating arcs are removed everywhere **except the rating screen** (`features/rating`: scatter view and its list view, one screen with a toggle), kept as a debug / demo tool.
- **O3** The author star moves to the **top-end** corner; the presence dot stays bottom-end.
- **O4** The «linked dots» mutual-trust mark leaves avatars too (except the rating screen).

## 2. How visibility works (the model this plan presents)

```
see each other := (viewer trusts subject OR viewer→subject MR > 0)
              AND (subject trusts viewer OR subject→viewer MR > 0)
```

Symmetric, global context (`person_visibility_peers`, D14). On top: the **bond**, members of the same open-family or `reviewOpen` Request see each other until the window ends or membership ends (ADR 0008 B-D3). Post membership is not a bond (A7). Blocks override all.

What it gives: forward / send a Request to the person; presence on the Field; reading their active discoverable Requests (trust visibility only, never through the bond, B-D4).

**Operation-specific exception, not part of reachability:** `ForwardCandidate.isBudPostMember` marks a server-vetted invite candidate while creating a bud from a Post (set only by `loadPostBudInviteCandidates`). It applies to that operation only.

## 3. Reach state: one domain derivation

New pure domain type next to `Profile` (`packages/client/lib/domain/entity/`): `PersonVisibilityState` moves there from `ui/model` with the same five values (`mutual`, `sharedContext`, `viewerOnly`, `subjectOnly`, `neither`), plus `personVisibilityStateOf(Profile)` and `isReachable` (state ∈ {mutual, sharedContext}).

- **Authoritative input:** the profile's own fields, including `Profile.sharesActiveContext`, which every `UserPublicModel` fragment already carries (`data/gql/user_public_model.graphql`, mapper `data/model/user_public_model.dart:29`). No separate boolean argument.
- `PersonActionPolicy` delegates to it (its `sharesActiveContext` parameter goes away). The profile page keeps loading `sharedContexts` only for the Request title in copy; when the list is empty or not loaded yet, the copy falls back to the title-less wording (no `sharedContexts.first` on an empty list).
- **Graph / Field panel loading policy:** the Field opens the panel with a synthetic profile that lacks bond / MR data (`constellation_cubit.dart` ~6542), and a failed authoritative read keeps it (`graph_person_context_cubit.dart` ~105). The panel shows a reach line only once the authoritative profile has loaded (a loaded marker in `GraphPersonContextState`); while loading or after a failed read it shows no reach line, never a false «not visible».
- Consumers switched to it: `ForwardCandidate.isReachable` (= `isReachable` OR `isBudPostMember`), `PersonForwardScreen` / `PersonForwardState` / `PersonForwardCubit.send` and its policy construction, lineage suggestions in client `forward_case.dart:249`, the profile, the graph / Field panel.
- **Kept separate:** availability (pause), involvement, self and block gates stay action gates in their current places; the one-direction «involved people» predicate in `forward_state.dart:244` (`viewerCanSeeSubject || sharesActiveContext`) is a list scope, not reachability, and stays as is; `Profile.isMutuallyVisible` stays as the trust-only predicate (rating screen, legends) and is no longer read by any reachability consumer.

## 4. What is shown, and where

### 4.1 Copy (RU primary; final wording checked at 375×667 and text scale 1.3 in the bead)

Short form = picker / People rows. Long form = profile / panel. Remedies (trust, mechanism) live only in the profile's ⓘ sheet; no claim that «a shared contact» fixes it. No gendered pronouns.

| State | Short (rows) | Long (profile / panel) |
|---|---|---|
| mutual | — (nothing) | «Вы видите друг друга» |
| sharedContext | «Вместе в запросе» | «Видите друг друга, пока оба участвуете в запросе «{title}»» / fallback «…в общем запросе» |
| viewerOnly | «Не видит вас» | «Этот человек пока не видит вас — запрос ему не отправить» |
| subjectOnly | «Вы не видите этого человека» | «Вы пока не видите этого человека — запрос ему не отправить» |
| neither | «Вы не видите друг друга» | «Вы пока не видите друг друга — запрос не отправить» |

New keys are introduced in the first unit that uses them (U4) and reused later.

### 4.2 Forward picker line 2: precedence

`forwardRecipientLine2` (`forward/ui/model/forward_recipient_row_host.dart`) keeps its chain; the change is where the reach text sits in it. From highest:

1. Involvement that makes the person ineligible (author, declined, …): existing relation text, unchanged.
2. Not reachable (state ∉ {mutual, sharedContext} and not `isBudPostMember`): the short reach text from §4.1 replaces the generic `notReachable` («Недоступен»), neutral tone.
3. Server reach explanation (`_forwardReachReasonLine2`), unchanged.
4. Paused availability, unchanged.
5. Tier evidence label, unchanged.
6. Reachable through the bond only (`sharedContext`): «Вместе в запросе», info tone.
7. Presence + relation, unchanged.

Suppressed line 2 (exploration rows, `showPresenceLine: false`, `forward_band_strip.dart` ~166): the not-reachable text (2) overrides suppression, like the paused line already does (a person who cannot be picked must say why); the bond text (6) does not.

The avatar Tooltip/Semantics that named the eye (`_ForwardPickerContactAvatar`) goes; row semantics carry the line-2 text. Mutual trust is not added to line 2 (it would be displaced by tiers); the candidate context sheet (`forward_candidate_context_sheet.dart`) shows «Взаимное доверие» in its routing-reason block, without arcs or badge.

### 4.3 Profile, panel, People list, Field

- **Profile** (`_ProfileVisibilitySection`): the row always shows (it is the explanation place), long copy from §4.1, leading icon `Icons.link` / `Icons.link_off` instead of the eye, ⓘ sheet kept; sheet copy that says «глаз / eye» is rewritten (`profileEyeTrustNote` and the `profileEye*` keys).
- **Graph / Field person panel** (`GraphPersonContextPanel`, used by the Field at `constellation_body.dart` ~1601): same long copy and icon, no ⓘ (the profile is one tap away). On the Field, when `ConstellationPresenceLine` already explains a bond / temporary presence, the panel's `sharedContext` reach line is not shown (no duplicate explanation).
- **People list** (`NetworkPersonCard`): no badge; short text only for `viewerOnly` among people the viewer trusts («Не видит вас»).
- **Field node trust disc** stays (a map node has no text row, #643). `contactOnly` = a direct contact outside visible / bond / temporary sets (server `constellation_field_snapshot_reader.dart` ~100–125); the viewer's outgoing trust is known, so it is **drawn with the `youTrust` style** (arrow disc, one-way rim) instead of the eye. The client does **not** infer the reverse direction from the enum: the panel's reach text comes from §3 on the loaded profile. `ConstellationTrustBadge.contactOnly` stays as a data value; its Text-view copy (`constellation_text_view.dart` ~478) and legend hint (`graph_legend_content.dart` ~483, `constellationTrustContactOnly*`) are reworded to «you trust them; not in your visible field» without the eye.

### 4.4 Nowhere

No reach or trust glyph on avatars in chat, Request People tab, help offers, facepiles, My Work rows, Updates, graph nodes, legends — except the rating screen.

## 5. Slot map

| Slot | Avatars (everywhere) | Field nodes | Graph nodes (forwards / trust / genealogy) |
|---|---|---|---|
| top-start | — | object state if any (pin-state: blocked / unavailable / account deleted; request status), else trust disc | — |
| top-end | author star | unread / attention dot (existing, `body.topRight` → end) | «forwarded on» |
| bottom-end | presence dot | forward-tree outcome marks (✓ ✋ ✕ · ○) | — |
| bottom-start | — | +N count | +N count (anonymous-forwarders count wins over hidden-neighbour count when both apply) |
| bottom-centre (below) | — | — | recipient marker label (unchanged) |

Rules: all overlays use `PositionedDirectional` / start-end geometry, never `left` / `right`. One badge per slot; where two candidates exist the precedence in the table decides (object state beats relation: a blocked or deleted person shows the state, not the trust disc). Written into `docs/tentura-design-system.md`.

## 6. Eye glyph: one family of meanings

Keep: Watching / stop watching (`visibility` / `visibility_off`), hide / hidden on the Field, «show seed» (`remove_red_eye`), fact visibility changed, Post discoverable warning, capability tag `scout` (out of scope).

Remove: people visibility (all surfaces above); Updates read / unread → `Icons.mark_email_read_outlined` / `Icons.mark_email_unread_outlined` (tooltips and semantics unchanged); anonymous-forwarders node → `Icons.group_outlined` with the count badge.

## 7. Units (bead candidates)

**REUSE CONTRACT (every unit, blocking acceptance):** extend `TenturaAvatar`, `SelfAwareAvatar`, `PresenceAvatar`, `ContactBadgeLegend`, `ForwardRecipientLine2` / `forwardRecipientLine2`, `ProfileFactRow`, `GraphPersonContextPanel`, `ConstellationMarkerBadge`, `TenturaCountBadge`, `PersonActionPolicy`; no parallel widget, row, legend or policy. **Evidence (AGENTS.md `0-evidence-real-path`):** each claimed behaviour has a test that fails before the change; at least one test per unit goes through the real GQL mapper / repository → cubit → widget path; UI units include a 375×667 RU check. Generated l10n is regenerated, never hand-edited.

- **U1 Reach state in domain.** §3. Tests: state table over `Profile` fixtures; a bond-only profile from the real `UserPublicModel` mapper is `sharedContext` and reachable in `ForwardCandidate`, `PersonForwardState` / `send`, lineage suggestions and `PersonActionPolicy`; a bud-post candidate stays selectable only through `isBudPostMember`; a blocked / paused person stays non-actionable. Fail-before: the person-forward and lineage cases.
- **U2 Avatar: remove eye, mutual mark, arcs; drop dead API.** `TenturaAvatar` loses `withContactBadge`, `overlayBadge` and the 64 px rule; eye, mutual mark and arcs paint only behind one explicit flag used by the rating screen (`rating_list_tile.dart`, `rating_scatter_view.dart`, `_ScatterBadgeLegend`). Parameters removed from `SelfAwareAvatar` / `PresenceAvatar`. Call sites: forward picker, candidate sheet, `NetworkPersonCard`, `graph_person_context_panel.dart`, `graph_node_widget.dart` (all avatar branches) and `graph_body.dart:674`, profile hero and blocked profile, `lib/ui/preview/avatar_rated_preview.dart`. `ContactBadgeLegend` is used only by the rating screen (removed from `graph_legend_content.dart` and `trust_info_sheet.dart`). Tests: rating list and scatter still paint eye and arcs (painter present); picker row, People card, graph node and panel avatars paint neither (no `_AvatarBadgePainter` / `_RatingArcsPainter` in their subtree).
- **U3 Avatar and facepile slots.** Author star → top-end, presence dot bottom-end, `PositionedDirectional`; facepile faces and dot layer both start-based. Widget tests LTR + RTL: star and dot rects do not intersect on a medium avatar; positions mirror; in an RTL facepile each dot sits on its own face.
- **U4 Forward picker reach text.** §4.1 short copy + §4.2 precedence; eye Tooltip/Semantics removed; candidate sheet «Взаимное доверие» routing reason. Widget tests per state and per precedence pair (not reachable vs declined, bond vs tier label, bond vs paused) at 375×667 RU; one test through the real candidates mapper.
- **U5 Profile, panel, People list reach text.** §4.3 profile / panel / People and the panel loading policy (§3); `profileEye*` keys renamed `profileReach*` in RU + EN ARB, rating-screen consumers included; empty `sharedContexts` fallback; Field panel suppression next to `ConstellationPresenceLine`. Widget tests per state on profile and panel; profile with bond and empty `sharedContexts` renders the fallback without throwing.
- **U6 Field badges.** `contactOnly` drawn with the `youTrust` style (assert `constellationTrustBadgeStyle(contactOnly)` equals the `youTrust` style and the rim is non-null; the painter receives that style); Text-view and legend copy for `contactOnly`; pin-state precedence over the trust disc in top-start; unread dot end-anchored (`body.topRight` → directional). Keep the node semantics labels added by pu32.6 / 71br.4. Tests: transformed badge rects do not intersect in LTR and RTL at close and overview zoom for a person with trust disc + unread dot and for a Request with status badge + unread dot; a blocked pinned person shows the pin-state badge and no trust disc.
- **U7 Graph nodes and Updates icons.** `GraphNodeWidget`: «forwarded on» → top-end, +N counts → bottom-start with the §5 precedence, anonymous-forwarders node icon → `Icons.group_outlined`, all directional; Updates read / unread icons → mark-email icons, tooltip and semantics label unchanged. Tests: forwards-graph node with forwarded-on + hidden count + recipient label has non-intersecting rects; ghost node shows `group_outlined`; Updates tile semantics unchanged and icon swapped.
- **U8 Docs, dead code, audit.** Rewrite the whole «Icons & graph legend» section of `docs/relationship-states.md` and reconcile `docs/beacon-visibility-matrix.md` terminology and read rules with `CONTEXT.md` § Beacon visibility (not only the eye rows); add §5 to `docs/tentura-design-system.md` and update its `TenturaAvatar` API prose; remove ARB keys left unused and regenerate; audit scope `packages/client/lib` + `packages/client/test`: no `withContactBadge`, `overlayBadge`, `kTenturaAvatarBadgeMaxSize`; duplicate-widget audit (every new Widget subclass and what it extends).

Order (each blocks the next): U1 → U2 → U3 → U4 → U5 → U6 → U7 → U8. U6 additionally waits for pu32.6 and 71br.4 (Field node semantics in the same files).

## 8. Out of scope

Server visibility rules, the candidate query, Field membership, capability `scout` icon, navbar count badges, request attention indicators (their position is only re-anchored, §5).

## 9. Review log

Rev 2 applies Astra's review of rev 1: reach derivation moved to domain (P1-1); authoritative input = `Profile.sharesActiveContext`, empty-list fallback (P1-2); person-forward and lineage consumers added (P1-3); `isBudPostMember` narrowed to the bud operation (P1-4); Field unread dot reserved, status badge not moved into it (P1-5); `contactOnly` drawn as known outgoing trust only, no reverse inference (P2-6); picker precedence table, mutual-trust text moved to the candidate sheet (P2-7); graph / facepile slot precedence and RTL faces (P2-8); fail-before and real-path acceptance per unit (P2-9); RU copy without unsupported remedy or gendered pronoun (P2-10); inventory corrections: `_ProfileVisibilitySection`, panel has no ⓘ, `ConstellationPresenceLine`, `graph_body.dart`, Text-view / legend copy (P3-11); U8 doc scope, audit scope, generated l10n, keys introduced in U4 (P3-12).

Rev 3 applies Astra's second pass: Field-panel loading policy (no reach line until the authoritative profile loads, none after a failed read); not-reachable text overrides line-2 suppression, bond text does not; U6 covers Request status + unread at close and overview zoom; the person-forward `ProfileFetchException` reset is described correctly and preserved.
