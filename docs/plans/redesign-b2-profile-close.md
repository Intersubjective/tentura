# Profile (#1386) — close audit

The inventory compares each `tentura-hngk.1`–`tentura-hngk.7` commit to its
own parent, excluding interleaved work from other beads. PF8 adds no widgets.

## Widget inventory and reuse

| Bead | Added Widget subclass | Extends | In-place changes and retirements |
|---|---|---|---|
| PF1 | `ProfileIdentityHeader` | `StatelessWidget` | Replaces `_ProfileAvatarSection` and the inline own-profile avatar block. Both bodies use the same header; it composes `TenturaAvatar.big` and reuses `ProfileMemberSinceLine`. `ProfileScreen` and `ProfileViewScreen` change from `StatelessWidget` to `StatefulWidget` for title state; they are not new screens. |
| PF2 | None | — | Retires `_ProfilePrimaryAction` and `_ProfileSecondaryActions` in favor of one builder in `ProfileViewBody`, using the existing `PersonActionPolicy`. |
| PF3 | `PersonAutoTagsRow` | `StatelessWidget` | Extracts automatic facts from `PersonTagsBlock` for the relationship card and existing tag surfaces. It uses the same `PeopleTagsCase.autoTagsOf` and `PersonTagChip`, not a second tag block. `_ProfileTrustRelationLine` changes from `StatelessWidget` to `StatefulWidget` and keeps `TrustToggleLine`. |
| PF4 | None | — | Reuses `PersonTagsBlock`, `MutualTrustTagSuggestion`, `CapabilityTagFilterChip` and `EditCapabilitiesDialog` in separate private-tag and capability cards. |
| PF5 | None | — | Keeps `ProfileSharedBeaconsSliver`, `BeaconCardShell` and `BeaconCardHeaderRow`; retires `_CoHelpOfferedBeaconCard`, `_LifecyclePill` and `BeaconCardPill`. Evolves `MutualFriendsButton` in place and keeps `MutualFriendsSheet` and `ProfileViewNetworkGroup`. |
| PF6 | None | — | Evolves `ProfileBody`, `OwnProfileAvailabilityControl` and the app-bar builder; composes `TenturaTechCard`, `TenturaMenuGroup` and `TenturaMenuTile`. |
| PF7 | None | — | Evolves `TenturaSupportingPaneLayout` in place and reuses `TenturaListDetailLayout`. Retires `ProfileViewNetworkSliver` and keeps `ProfileViewNetworkGroup`. |
| PF8 | None | — | Catalog and docs cleanup only. |

## Localization

`profileYourTagsFor` was the only message orphaned by PF2–PF6. PF8 removes
it and its placeholder metadata from both catalogs. The private tags card
uses `profilePrivateTagsTitle`; the shared capability editor for both members
and placeholders still uses `capabilityEditorTitle` with the person's name.
Keys such as `labelForward`, `peopleTagsAutomatic`, and `profileOverflowEdit`
still have callers. The existing catalog check expects no unused entries and
checks that the generated localizations agree with a fresh generation.

## Structural coverage in place of screenshots

| Surface | Structural test coverage |
|---|---|
| Own profile | `own_profile_layout_matrix_test.dart`: 390×844 and 1440×900, light and dark; also Russian at 375×667 with 1.3× text, a long name, empty bio and paused availability. |
| Another person's profile | `profile_view_desktop_composition_test.dart`: the GraphQL identity response goes through `ProfileRepository` and `ProfileViewCubit` into the screen at 390×844 and 1440×900, light and dark; also Russian at 375×667 with 1.3× text. |
| Private tags and shared Requests | `profile_view_body_people_tags_test.dart` and `profile_shared_requests_layout_test.dart`: card structure at both widths in both themes. The private-tag test also checks the Russian card copy at 375×667 with 1.3× text. |
| Shared editor on a placeholder | `phantom_capability_picker_test.dart`: the dialog retains its name-bearing title, including at 375×667 in Russian, and the wire-backed save still targets the placeholder. |

PF8 changes no interaction, Request state, or network path. The table covers
both profile surfaces plus the shared editor that retained the title. Visual
QA and screenshot capture are separate from this structural check.
