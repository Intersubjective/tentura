# People (#1383) — close audit

The inventory checks `tentura-kd9o.1`–`tentura-kd9o.9` individually to
exclude interleaved work. It also checks `tentura-kd9o.11`, the People tags
follow-up already in this checkout.

## Widget inventory and reuse

**New Widget subclasses: none.** PEO-8 changed the bases of two existing
classes; the two additions permitted by the reuse contract are implemented
by composing existing widgets, not by declaring subclasses.

| Bead | Added or evolved Widget declaration | Extends | Reuse decision |
|---|---|---|---|
| `kd9o.1` | None | — | Evolves `FriendsScreen` and `FriendsAppBarActions`; uses `TenturaPageTitle`, `TenturaPrimaryTabBar`, and `TenturaCountBadge`. |
| `kd9o.2` | None | — | `PeopleOrderedList` and `PeopleWithoutAccounts` group rows with `TenturaSectionHeader` and `TenturaTechCard`. |
| `kd9o.3` | None | — | `NetworkPersonCard` uses `TenturaListRow` for its row and selection. |
| `kd9o.4` | None | — | The existing placeholder `_PersonRow` uses `TenturaListRow` and `PrivatePersonAvatar.phantom`. `buildInviteCopyLinkButton` builds the shared row action from `TenturaTextAction` and `IconButton`. |
| `kd9o.5` | None | — | Restyles the existing shared `PersonTagChip`. |
| `kd9o.6` | None | — | Pending and accepted invitations keep their existing row adapters on `TenturaListRow`; the pending row shares the copy action with `_PersonRow`. The filter and empty states use `TenturaFilterChipRow` and `TenturaEmptyState`. |
| `kd9o.7` | None | — | Uses `TenturaSearchField`; no People-only search widget. |
| `kd9o.8` | `FriendsScreen`, `PeopleListPane` (base changes only) | `StatelessWidget`, `StatefulWidget`, respectively | Reuses `TenturaListDetailLayout` and the existing People pane. `peopleDetailHint` is a `Builder` with text and no action, not another empty-state layout. `PeopleListPaneState` extends `State<PeopleListPane>` and is not a Widget. |
| `kd9o.9` | None | — | Uses `TenturaFirstLoadGate` and the same card and row primitives for loading. |
| `kd9o.11` | None | — | Evolves the existing `PeopleTagsScreen` and `_TagRow`. |
| `kd9o.10` (close) | None | — | No remaining parallel People caller to migrate. |

## Localization

PEO-6 already removed `invitationPendingWaiting` and its metadata from both
ARBs when it switched the age line to `invitePendingCreatedAgo`. It has no
remaining caller. All keys introduced by the block still have non-generated
client `lib/` callers: `peopleRootSubtitle`, `friendsHowTrustWorks`,
`friendsPeopleSectionTrusted`, `personCopyLinkFor`, `invitePendingCreatedAgo`,
`inviteEditName`, `peopleDetailHintTitle`, and `peopleDetailHintBody`. The
People tags follow-up's `peopleTagsEmpty` is used by `PeopleTagsScreen`.

The edited `friendsPeopleNewReasonMutual` and the retained keys whose callers
changed also have references in `lib/`. In particular, `trustInfoTitle` still
serves the trust info sheet, and `invitationAddresseeEditTitle` still serves
the rename prompt; `friendsHowTrustWorks` and `inviteEditName` are menu
labels, not replacements for those titles. No further ARB removal is needed.

## Structural coverage

`friends_people_search_test.dart` and `friends_invites_segment_list_test.dart`
cover 390×844 and 1440×900 in light and dark, plus Russian at 375×667.
The search tests include the Field GraphQL response through the repository
and store into the People list. The invitation tests include a GraphQL
response through `InvitationRepository` to the pending row and its edit
flow. `people_desktop_list_detail_test.dart` covers the desktop hint and
shared list pane. No screenshot or golden is needed for this audit.
