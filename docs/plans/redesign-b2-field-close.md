# Field style pass — close audit

The inventory compares each `tentura-y8fo` implementation commit with its
parent so interleaved Field R3 work is not attributed to the style pass.
The F1 prerequisite shipped separately with the theme. The R3 reconciliation
and style follow-up add no style-pass Widget declarations.

| Plan bead (commit) | Added Widget subclass | Extends | Reuse decision |
|---|---|---|---|
| F1 (`96a97c039`, theme U1b) | None | — | Replaces the backdrop color extension with `TenturaFieldColors` (`ThemeExtension<TenturaFieldColors>`), not a widget. The canvas and legend share its roles. |
| F2 (`9503f6d39`) | None | — | Restyles the existing canvas label plates, selection rings and Request status marker. `ConstellationRequestLabel` was already retired by DSC-8; no replacement was added. |
| F3 (`123604100`) | None | — | Evolves the existing Field top chrome, `ConstellationVisibilityBar`, `ConstellationTagRow`, `PersonTagChip` and `AutoTagChip` in place. |
| F4 (`e3067bbd2`) | None | — | Evolves the existing camera controls, minimap, overflow chips and floating bars. `TenturaShadows` is a token helper, not a widget. |
| F5 (`9d4f398c5`) | None | — | Field notices, including the hold hint, empty filter and no-contacts banner, render through `TenturaNotice`. Link proposals and List groups use `TenturaTechCard`; List headers use `TenturaSectionHeader`. The preview sheets share their existing frame and use `TenturaSheetHeader`. |
| F6 (`f8c785d8c`) | None | — | Updates `TenturaTagColors` in place, keeping the eight stored color IDs. |
| Close (`tentura-y8fo.6`) | None | — | No remaining parallel widget or caller to migrate. |

**Complete list of new Widget subclasses: none.** No new class duplicates a
role in the Field reuse contract or the design-system role table. The Field
List uses `TenturaUnreadDot`; the Field-specific search layouts remain the
explicit D4 exception to search consolidation.

## Localization

The style commits did not add or edit either ARB. The catalog identifiers
referenced by changed lines in those commits were cross-checked with
`git grep -w` against tracked client `lib/`: every one still has a caller.
Both catalogs have the same message keys. R3 already removed
`constellationUnspecified` from both when the preview changed. No further
catalog edits are needed, and no generated files changed.

## Structural coverage

Existing tests under `packages/client/test/features/constellation/` supply
the structural evidence for the close; there is no new runtime behavior.

| Surface | Evidence |
|---|---|
| Map label plates | `constellation_not_on_tentura_test.dart` checks the label styling at 390×844 and 1440×900 in light and dark. |
| Map floating controls | `constellation_floating_controls_ru_phone_test.dart` feeds a GraphQL response through the repository and cubit to the Field and checks the minimap and hold hint at 375×667 and 390×844 in Russian, in both themes. |
| List and notices | `constellation_list_view_ru_scale_test.dart` checks section headers, person cards and notices in light and dark at 390×844 and 1440×900, plus Russian at 375×667. |
| Tag palette on the Map | `constellation_tag_hull_wire_test.dart` checks the rendered palette from wire data at 390×844 and 1440×900 in both themes. |
