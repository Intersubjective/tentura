# B2 cross-app alignment audit

One pass after the Field close (`0030adfa7`), 2026-12-18. Measurements are logical pixels. The two phone viewports were 375×667 and 390×667; the larger viewports were 768×900 and 1440×900.

## How to read the results

Each cell is one result. **G** means both edges match the active `screenHPadding`: 16 compact, 24 regular, 32 expanded. For a centered, capped list the measured offset from its pane is the larger of G and half the unused width. Measure from the owning pane, not through the rail or an adjacent detail pane. The expanded Requests desk caps at 1024, the standard list at 720. A two-column desk has a 12 gap between cells. A finding ID means the corrected result is detailed below. Absence reflects the 600 dp shell breakpoint, not a missing sample.

- **Screens and chrome:** Chrome with the QA People → profile journey and published Request and Post fixtures. For this pass, repeated the `populatedScreenGeometry` measurements after switching Settings locale and theme at each width, checking the resolved locale and brightness. Measured the Requests scroll and first card, detail header, Activity title, Posts feed, preview inside the full-bleed Post pin, People row, Profile identity, Field person and filter sheet action line. Checked the top bar and active navigation on Requests. The committed browser journey runs the same route checks in the default settings.
- **Shared components:** `b2_alignment_geometry_test.dart` uses the bundled font at 1.3×, short and wrapped EN/RU (including Достопримечательности), both directions and both themes. The tile and Post avatar start at the text block top; the person avatar and sheet icon are centered. Card contents start 16 inside the card, avatar to text is 12, sheet icon to text is 8. Text starts, line baselines, non-overlap, trailing bounds, reflected positions, 24 section / 12 heading, row and card gaps, body height ≥48 and hit dispatch at the edges of a 48×48 square are checked structurally.
- **Interaction and content:** `shared_action_edges_web_test.dart` exercises Request body, overflow and offer; Post and draft bodies, Open, menu and Continue; person menu and row; section info and sheet close. These are the edge-touch sample, not a test of every destination in the app. `people_root_chrome_test.dart`, `requests_preview_identity_wire_test.dart` and `post_feed_card_footer_test.dart` check populated groups, identity/order and destinations. `tentura_section_header_test.dart` checks populated and wrapped headings.

## Results

### 375 dp

| Surface | Width | Light EN | Light RU | Dark EN | Dark RU |
|---|---:|---|---|---|---|
| Requests list | 375 | OK G | OK G | OK G | OK G |
| Request detail | 375 | OK G | OK G | OK G | OK G |
| Activity | 375 | A1 A2 | A1 A2 | A1 A2 | A1 A2 |
| Posts list | 375 | OK G | OK G | OK G | OK G |
| Post detail | 375 | OK G | OK G | OK G | OK G |
| People | 375 | OK G | OK G | OK G | OK G |
| Profile | 375 | V2 V3 | V2 V3 | V2 V3 | V2 V3 |
| Field list | 375 | OK G | OK G | OK G | OK G |
| Field sheets | 375 | OK G, end 0 | OK G, end 0 | OK G, end 0 | OK G, end 0 |
| App bar | 375 | OK ≥48 | OK ≥48 | OK ≥48 | OK ≥48 |
| Bottom bar | 375 | OK full width | OK full width | OK full width | OK full width |
| Side rail | 375 | Absent: bottom navigation | Absent: bottom navigation | Absent: bottom navigation | Absent: bottom navigation |
| Request cards | 375 | R1 R2 R3 | R1 R2 R3 | R1 R2 R3 | R1 R2 R3 |
| Person rows | 375 | OK G | OK G | OK G | OK G |
| Post cards | 375 | OK G | OK G | OK G | OK G |
| Section card groups | 375 | S1 | S1 | S1 | S1 |

### 390 dp

| Surface | Width | Light EN | Light RU | Dark EN | Dark RU |
|---|---:|---|---|---|---|
| Requests list | 390 | OK G | OK G | OK G | OK G |
| Request detail | 390 | OK G | OK G | OK G | OK G |
| Activity | 390 | A1 A2 | A1 A2 | A1 A2 | A1 A2 |
| Posts list | 390 | OK G | OK G | OK G | OK G |
| Post detail | 390 | OK G | OK G | OK G | OK G |
| People | 390 | OK G | OK G | OK G | OK G |
| Profile | 390 | V2 V3 | V2 V3 | V2 V3 | V2 V3 |
| Field list | 390 | OK G | OK G | OK G | OK G |
| Field sheets | 390 | OK G, end 0 | OK G, end 0 | OK G, end 0 | OK G, end 0 |
| App bar | 390 | OK ≥48 | OK ≥48 | OK ≥48 | OK ≥48 |
| Bottom bar | 390 | OK full width | OK full width | OK full width | OK full width |
| Side rail | 390 | Absent: bottom navigation | Absent: bottom navigation | Absent: bottom navigation | Absent: bottom navigation |
| Request cards | 390 | R1 R2 R3 | R1 R2 R3 | R1 R2 R3 | R1 R2 R3 |
| Person rows | 390 | OK G | OK G | OK G | OK G |
| Post cards | 390 | OK G | OK G | OK G | OK G |
| Section card groups | 390 | S1 | S1 | S1 | S1 |

### 768 dp

| Surface | Width | Light EN | Light RU | Dark EN | Dark RU |
|---|---:|---|---|---|---|
| Requests list | 768 | OK G | OK G | OK G | OK G |
| Request detail | 768 | OK G | OK G | OK G | OK G |
| Activity | 768 | A1 A2 | A1 A2 | A1 A2 | A1 A2 |
| Posts list | 768 | OK G | OK G | OK G | OK G |
| Post detail | 768 | OK G | OK G | OK G | OK G |
| People | 768 | OK G | OK G | OK G | OK G |
| Profile | 768 | V1 V2 V3 | V1 V2 V3 | V1 V2 V3 | V1 V2 V3 |
| Field list | 768 | OK G | OK G | OK G | OK G |
| Field sheets | 768 | OK G, end 0 | OK G, end 0 | OK G, end 0 | OK G, end 0 |
| App bar | 768 | OK ≥48 | OK ≥48 | OK ≥48 | OK ≥48 |
| Bottom bar | 768 | Absent: rail replaces bar | Absent: rail replaces bar | Absent: rail replaces bar | Absent: rail replaces bar |
| Side rail | 768 | OK start 0 | OK start 0 | OK start 0 | OK start 0 |
| Request cards | 768 | R1 R2 R3 | R1 R2 R3 | R1 R2 R3 | R1 R2 R3 |
| Person rows | 768 | OK G | OK G | OK G | OK G |
| Post cards | 768 | OK G | OK G | OK G | OK G |
| Section card groups | 768 | S1 | S1 | S1 | S1 |

### 1440 dp

| Surface | Width | Light EN | Light RU | Dark EN | Dark RU |
|---|---:|---|---|---|---|
| Requests list | 1440 | OK G | OK G | OK G | OK G |
| Request detail | 1440 | OK G | OK G | OK G | OK G |
| Activity | 1440 | A1 A2 | A1 A2 | A1 A2 | A1 A2 |
| Posts list | 1440 | OK G | OK G | OK G | OK G |
| Post detail | 1440 | OK G | OK G | OK G | OK G |
| People | 1440 | P1 | P1 | P1 | P1 |
| Profile | 1440 | V1 V2 V3 | V1 V2 V3 | V1 V2 V3 | V1 V2 V3 |
| Field list | 1440 | OK G | OK G | OK G | OK G |
| Field sheets | 1440 | OK G, end 0 | OK G, end 0 | OK G, end 0 | OK G, end 0 |
| App bar | 1440 | OK ≥48 | OK ≥48 | OK ≥48 | OK ≥48 |
| Bottom bar | 1440 | Absent: rail replaces bar | Absent: rail replaces bar | Absent: rail replaces bar | Absent: rail replaces bar |
| Side rail | 1440 | OK start 0 | OK start 0 | OK start 0 | OK start 0 |
| Request cards | 1440 | R1 R2 R3 | R1 R2 R3 | R1 R2 R3 | R1 R2 R3 |
| Person rows | 1440 | OK G | OK G | OK G | OK G |
| Post cards | 1440 | F1 | F1 | F1 | F1 |
| Section card groups | 1440 | S1 | S1 | S1 | S1 |

## Findings and disposition

Repeated combinations with the same cause are grouped. Values from the shared layout constraints apply across themes and locales; the inline unread example was measured on the English 1440 feed. Distances are per edge unless noted. Δ is absolute alphabetic baseline difference at 1.3×. For wrapping labels compare the first visible line rather than the center of the whole paragraph.

| ID | Surface | Width | Theme | Locale | Before | After | Cause | Fix |
|---|---|---|---|---|---|---|---|---|
| A1 | Activity | 375, 390, 768, 1440 | Light, dark | EN, RU | 32, 32, 40, 265.5 | 16, 16, 24, 249.5 | A row inset was added inside the already padded, capped column. | Let Inbox own the gutter for the title, pinned header and cards; switch off the day header's standalone inset here. |
| A2 | Activity | 375, 390, 768, 1440 | Light, dark | EN, RU | 4 between pinned cards, 14 after heading | 12 and 12 | Two tight insets met between cards and one was added to the header gap. | Use cardGap only between list items. |
| P1 | People | 1440 | Light, dark | EN, RU | 16 | 32 | Split list forced compact padding for the tabs, header and grouped rows. | Read the pane's screenHPadding in both modes. |
| V1 | Profile | 768, 1440 | Light, dark | EN, RU | 16, 16 | 24, 32 | Slivers used fixed interior card padding at the page edge. | Use screenHPadding on the header, primary, supporting and shared Request sections. |
| V2 | Profile | 375, 390, 768, 1440 | Light, dark | EN, RU | 32 between sections, 24 after shared heading | 24 and 12 | Consecutive card insets stacked; first child repeated headingGap. | Use half sectionGap on each vertical edge and cardGap only between cards. |
| V3 | Profile | 375, 390, 768, 1440 | Light, dark | EN, RU | 8 above contribution strip | 12 | Legacy small padding separated adjacent rows. | Use rowGap on the conditional strip. |
| R1 | Request cards | 375, 390, 768, 1440 | Light, dark | EN, RU | 32×40 menu slot, edge hit body | 48×48 | Shared constraints clipped the menu target. | Budget kMinInteractiveDimension for both axes and use directional end alignment. |
| R2 | Request cards | 375, 390, 768, 1440 | Light, dark | EN, RU | 44 minimum, missed at ±23 vertically | 48 minimum | Dense text action shrank the pointer area to its visual height. | Use Material padded targets, retaining compact visual size. |
| R3 | Request cards | 375, 390, 768, 1440 | Light, dark | EN, RU | 4 stacked, 6 avatar gap, 4 compact icon gap | 2 stacked, 8 inline | Metadata used local dimensions, including in its fit calculation. | Use tightGap and iconTextGap in the layout and width budget. |
| F1 | Post cards | 1440 | Light, dark | EN, RU | Δ 0.79 inline | Δ ≤0.5 | Qualified count used 12/16 typography beside 14/20 metadata in a centered Wrap. | Use tabular labelLarge for qualified copy; preserve number-only badge sizing. |
| S1 | Section card groups | 375, 390, 768, 1440 | Light, dark | EN, RU | Δ 3.55 single line; centered between wrapped lines | Δ ≤0.5 | A centered Row placed the counter by box height. | Align the shared heading and counter by alphabetic baseline. |

Additional compact check (`request_attention_card_test.dart`): at 360 dp, RU, 1.3×, the padded timeline target brought the pinned Activity card to 529 dp (ceiling 528). Removing the extra 2 dp spacer between the divider and the already padded action row brings it to 527 dp without reducing the 48 dp target.

## Change inventory

- Shared: `tentura_section_header.dart`, `tentura_count_badge.dart`, `tentura_text_action.dart`, `beacon_card_primitives.dart`.
- People and Activity: `friends_screen.dart`, `activity_stream_view.dart`, `request_attention_card.dart`, `updates_feed_day_header.dart`.
- Profile: `profile_view_screen.dart`, `profile_view_body.dart`, `profile_shared_beacons_sliver.dart`.

The supplied red tests already span 12 files (seven widget/document/support and five browser/support); the fixes add eleven implementation files and no test files. The combined diff exceeds 12 files. No remaining finding is deferred: the fixes above cover the supplied failing checks and the spacing in their layouts. No new widget classes (`scripts/new_widgets_report.py 0030adfa7`), strings, data operations or routes. Checked feature `EdgeInsets` and `SizedBox` constructors for nonzero literal dimensions in the measured layouts, including Request metadata.
