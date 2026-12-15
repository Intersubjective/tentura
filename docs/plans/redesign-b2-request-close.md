# Request (#1384) — R11 close audit

The inventory below was checked against each R1–R10 and SC1–SC2 commit
individually, not a lane-wide diff (which includes unrelated work).

| Bead | Added or evolved Widget declaration | Extends | Reuse decision |
|---|---|---|---|
| R1 (`aafc4c7f5`) | `BeaconDetailHeader` | `StatelessWidget` | Replaces `BeaconViewAppBarTitle` and the showcase's `_AuthorAndStatus`; both surfaces use the same header and existing `BeaconImageGallery`. |
| R2–R5 | None | — | Existing tabs, room surface, offer tile and status card. `HelpOfferTile` supplies the attention presentation; the existing cubits own decisions. R5 retires `_LabeledLine` in favor of `_PlanRowFrame`, which backs the shared `TenturaListRow` anatomy for plan and status rows. |
| R6 (`cb2f13915`) | `BeaconHudEssenceSection` (base changed, not a new class) | `StatefulWidget` | The existing About section owns expansion. Questions, child requests and the watchlist Details sheet reuse their existing entry points. |
| R7–R8 | None | — | Existing outcome and showcase surfaces. |
| R9 (`bb84358b3`) | `BeaconPeopleTabBody` (base changed, not a new class) | `StatefulWidget` | The existing People body owns its preview expansion. |
| R10 | None | — | Restyles `HelpOfferTile` and removes `_DirectForwardChip`. |
| SC1–SC2 | None | — | Bubble actions, date separator and composer evolve the shared room/chat widgets. |
| R11 | None | — | Structural coverage extends the existing widget-test fixtures. |

No new declaration duplicates a reuse-contract class. The state classes for the
About section and People body extend `State<T>` and are not Widgets.

## Localization

R5 removed the retired step/counter strings and `beaconLiveSentToNobodyHint`;
R6 removed `beaconChildRequestsEmpty`, R8 removed `beaconShowcaseTeamEmpty`, and
R9 removed `beaconPeopleLensActiveHelpersHeading`. The existing localization
check resolves app accessors and generator inputs in both ARBs. Details copy
still serves the watchlist, and `beaconHudYouAuthorReview` still has consumers
outside the inline offer panel. `beaconChildCommandConflict` is a generator
input, not an orphaned Flutter accessor.

## Structural sweep

| Ticket states | Fixture | Primary action contract |
|---|---|---|
| 1 (owner with offer), 2 (People), 3 (owner without offers) | `request_offer_attention_panel_wire_test.dart` (HTTP fixture → Ferry → repositories → real `BeaconViewCubit` → Request screen) | Accept on the one-offer Overview and People; Forward when there are no offers. A tonal Forward is not counted as primary. |
| 4 (closed) | `beacon_view_closed_state_test.dart` | No filled Overview action; Discussion is read-only. |
| 5 (incoming) | `beacon_showcase_incoming_actions_test.dart` | Shared header, no tabs; Offer help is the sole filled action. |
| 6 (Details) | `inbox_watchlist_row_test.dart` | Opens from Watching, not from the Request screen. Sheet header and close control, no Request tabs or filled action in the sheet. |

The sweep uses 390×844 and 1440×900 in light/dark, with additional 375×667
Russian cases at 1.3×. It checks widget structure and layout exceptions, not
screenshots or pixel matches; browser and visual QA are separate.
