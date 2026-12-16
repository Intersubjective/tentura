# Post (#1385) — close audit

The inventory checks the five `tentura-j2hu.1`–`tentura-j2hu.5` commits
individually so changes from interleaved beads are not attributed to the
Post screen block.

| Bead | Added or evolved Widget declaration | Extends | Reuse decision |
|---|---|---|---|
| `j2hu.1` (`3006aef46`) | None | — | Reuses `TenturaTopBar` and evolves `PostRootPinCard`. The root People row uses `TenturaListRow` and `TenturaAvatarStack`; lifetime uses `TenturaLifetimePill`. Retires `_Title` and `_MembersLine`. |
| `j2hu.2` (`e56bc9fe2`) | `RoomMessageInlineImageAlbum` (base changed, not a new class) | `StatelessWidget` | Root and reply media reuse the existing room attachment widgets and `TenturaPhotoCollage`; no Post-only gallery or album. |
| `j2hu.3` (`a878c6e47`) | None | — | `BeaconRoomBody` composes `TenturaSectionHeader` for Replies and keeps the shared `BasicChatBody`, `BeaconRoomComposer`, `RoomMessageTile`, and `RoomDateSeparator`. |
| `j2hu.4` (`27feb068f`) | `PostDetailsContent` (new) | `StatefulWidget` | Extracts the existing details content, not a second details view. `PostInfoSheet` hosts it with `TenturaSheetBody` and `TenturaSheetHeader`; People still use `PostParticipantsList`. |
| `j2hu.5` (`2ba185591`) | `TenturaSupportingPaneScope` (base changed, not a new class) | `StatefulWidget` | Evolves the existing pane layout. The expanded Post hosts the same `PostDetailsContent` as the modal. |
| `j2hu.6` (close) | None | — | No remaining parallel widget or caller to migrate. |

`PostDetailsContent` is the only new Widget subclass. Its state and the
supporting-pane scope state extend `State<T>` and are not Widgets. No new
class duplicates a role prohibited by the Post reuse contract.

## Localization

Both ARBs already dropped `postCardMetaCanShare`, `postCardMetaInviteOnly`,
`postHeaderAuthorMembers`, `postHeaderMembers`, `postMenuInfo`, and
`postParticipantsTitle` when their callers moved. None has a remaining
caller. The keys added or edited by the block that remain in either ARB,
and the keys whose callers changed, were checked against non-generated
client `lib/`: every retained key still has a caller. No further removal is
needed. `postCloseForbiddenError` predates the block and is an input to
`generate_beacon_hierarchy_copy.dart`, not dead Post screen copy.

## Structural coverage

`post_details_pane_test.dart` checks the expanded pane at 1440×900 and the
phone sheet at 390×844, in light and dark, plus Russian at 375×667. It checks
that both hosts render the shared details and includes a desktop path from
HTTP response through Ferry, the repository, and the Post cubit to the
screen. `post_root_collage_real_path_test.dart` covers the root media wire
path. No screenshot or golden is needed for this audit.
