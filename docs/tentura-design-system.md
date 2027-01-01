# Tentura design system (Flutter client)

Operational, minimal, record-list UI for `packages/client`. Not a social feed, marketplace, or default Material “chunky” chrome.

## Source of truth in code

| Area | Location |
|------|----------|
| **Colours (single source)** | [`tentura_colors.dart`](../packages/client/lib/design_system/tentura_colors.dart) — `TenturaColorPalette.light` / `.dark` |
| Theme + `ThemeExtension` | [`tentura_theme.dart`](../packages/client/lib/design_system/tentura_theme.dart), [`tentura_tokens.dart`](../packages/client/lib/design_system/tentura_tokens.dart) |
| Text styles | [`tentura_text.dart`](../packages/client/lib/design_system/tentura_text.dart) |
| Window breakpoints | [`tentura_window_class.dart`](../packages/client/lib/design_system/tentura_window_class.dart), [`tentura_responsive_scope.dart`](../packages/client/lib/design_system/tentura_responsive_scope.dart) |
| Components | [`packages/client/lib/design_system/components/`](../packages/client/lib/design_system/components/) |
| Barrel export | [`tentura_design_system.dart`](../packages/client/lib/design_system/tentura_design_system.dart) |
| App wiring | [`packages/client/lib/app/app.dart`](../packages/client/lib/app/app.dart) uses `TenturaTheme.light()` / `dark()` + `TenturaResponsiveScope` |
| Adaptive shell | [`home_screen.dart`](../packages/client/lib/features/home/ui/screen/home_screen.dart) — bottom nav vs `NavigationRail` |
| Orientation policy | [`orientation_policy.dart`](../packages/client/lib/app/platform/orientation_policy.dart) (native vs web) |
| PWA manifest | [`packages/client/web/manifest.json`](../packages/client/web/manifest.json) |
| Theme compatibility | [`packages/client/lib/ui/theme.dart`](../packages/client/lib/ui/theme.dart) — `createAppTheme` for tests/previews |

Access tokens: `import 'package:tentura/design_system/tentura_design_system.dart';` then `context.tt` ([`TenturaThemeX`](../packages/client/lib/design_system/tentura_tokens.dart)).

## Colour system

[`TenturaColorPalette`](../packages/client/lib/design_system/tentura_colors.dart)
defines light and dark colours. `toColorScheme()` maps Material roles explicitly,
and `TenturaTokens.fromPalette` exposes operational colours through `context.tt`.
The photo stroke uses eight-digit ARGB.

| Palette role | Light | Dark | Use |
|---|---|---|---|
| `bg` / `card` / `inset` / `insetStrong` / `frame` | `#EFF3F8` / `#FFFFFF` / `#E3E9F0` / `#D3DCE5` / `#DDE4EC` | `#0E1216` / `#1F262D` / `#27313A` / `#394650` / `#161C22` | Page, card, recessed and desktop surfaces |
| `navSurface` / `navDivider` / `paneBorder` / `divider` | `#FFFFFF` / `#D3DCE5` / `#D5DEE8` / `#E3E9F0` | `#182129` / `#394650` / `#303B45` / `#303B45` | Bottom navigation and pane separation |
| `chipInCard` / `photoHairline` / `scrim` | `#E3E9F0` / `#0F000000` / `#000000` | `#313D48` / `#14FFFFFF` / `#000000` | In-card chips, inset photo stroke and modal scrim |
| `chipInCardBorder` | `#D3DCE5` | `#3E4C59` | In-card chip outline; `PersonTagChip` uses it only in dark mode |
| `text` / `textMuted` / `textFaint` / `icon` | `#181C20` / `#465563` / `#586673` / `#46515B` | `#E0E2E8` / `#BBC7D2` / `#A7B4C0` / `#C0CBD4` | Text tiers and neutral icon ink |
| `outline` / `outlineVariant` / `addTagOutline` | `#71787E` / `#C1C7CE` / `#7A848E` | `#8B9198` / `#41474D` / `#8A949E` | Control, decorative and add-tag outlines |
| `brand` / `onBrand` | `#006493` / `#FFFFFF` | `#8DCDFF` / `#00344F` | Primary actions, links and focus (Material primary) |
| `brandContainer` / `onBrandContainer` | `#C9E6FF` / `#001E30` | `#004B70` / `#C9E6FF` | Primary container and outgoing chat bubble |
| `selection` / `onSelection` | `#D2E5F5` / `#0C1D29` | `#304B5D` / `#D3E5F6` | Selection, tonal buttons and navigation indicator (Material secondary container) |
| `chatTints` | five sets, `TenturaChatTint` (neutral `#DFE3E7` / `#CED4DA` by default) | neutral `#131A21` / `#1E2831` | Area behind chat bubbles: base and pattern stroke, plus a stronger `swatch` that names the tint in the picker only. The reader picks one in Settings > Chat background; read it only through `TenturaChatBackground` |
| `attention` / `onAttention` | `#A8361C` / `#FFFFFF` | `#FFB4A0` / `#4D1609` | Decision action and ink (Material tertiary) |
| `attentionContainer` / `onAttentionContainer` | `#FFDBD1` / `#3A0B01` | `#5A2A20` / `#FFDBD1` | Decision card and its content ink |
| `attentionInset` / `attentionInsetBorder` | `#FFF1EC` / transparent | `#3D1D17` / `#7E3F31` | Recessed preview in a decision card and its optional border |
| `attentionCounter` / `onAttentionCounter` | `#FFDAD1` / `#7C2410` | `#5A2A20` / `#FFDBD1` | Decision count |
| `neutralCounter` / `onNeutralCounter` | `#E3E9F0` / `#40484F` | `#29333C` / `#C4CFD9` | Collection-size counters |
| `finishedTile` / `onFinishedTile` | `#E3E9F0` / `#52606D` | `#313D48` / `#C0CBD4` | Finished or archived Request tile |
| `good` / `goodContainer` / `onGoodContainer` | `#047857` / `#B7F1C4` / `#00210C` | `#7DDB9E` / `#00522A` / `#B7F1C4` | Positive outcomes |
| `warn` / `warnContainer` / `onWarnContainer` | `#B45309` / `#FEF3C7` / `#92400E` | `#FBBF24` / `#43300C` / `#FDE68A` | Risks and deadlines |
| `danger` / `onDanger` / `dangerContainer` / `onDangerContainer` | `#BA1A1A` / `#FFFFFF` / `#FFDAD6` / `#410002` | `#FFB4AB` / `#690005` / `#93000A` / `#FFDAD6` | Errors and destructive actions (Material error family) |
| `brandBorder` | 40% brand over card | 40% brand over card | “Mine” outlines via `tt.skyBorder` |
| `border` / `borderSubtle` / `borderStrong` | Aliases | Aliases | Compatibility accessors for `divider`, `divider` and `outline` |
| `info` | `brand` | `brand` | Informational tone |
| `graphEdgePath` / `graphPhantomAccent` | `#52637A` / `#6D28D9` | `#94A3B8` / `#C4B5FD` | Field person-path ink and private-entry outline |
| `activityGlow` | `#2A9BE0` | Midpoint of `graphEdgePath` and `brand` | Glow of recent activity on the Field (`TenturaFieldColors.activityGlow`) |
| `avatarHues` | Paired swatches | Paired swatches | Initials avatars |
| `brightness` | Light | Dark | Selects the palette and brightness-dependent colours |

### Attention semantics and tonal steps

Use attention (Material tertiary) only for items awaiting the viewer’s decision.
Inside an attention container, use `onAttentionContainer` for body text and
`TenturaInsetBox` for recessed content. Use attention-coloured text on `bg`,
`card` or `attentionInset`. Use warning ink on `bg` or `card`, and pair
`onWarnContainer` with `warnContainer` in recessed warning content.

Keep a visible tonal step in both themes from `bg` to `card` to `inset`,
from `bg` to `navSurface`, and from `frame` to the pane. Dark desktop panes
on `frame` also use a 1 px `paneBorder`.

### Re-theming

1. Open `tentura_colors.dart`.
2. Edit the values in `light` and/or `dark` — e.g. `brand`, `onBrand`, `brandContainer` and `onBrandContainer` to change the brand hue.
3. Run `flutter test test/design_system/tentura_color_palette_test.dart` (wrapped, see `AGENTS.md`): it fails if a pair drops below WCAG contrast (every text tier, `textFaint` included, ≥ 4.5:1 on `bg` and `card`; `textMuted` and `textFaint` also on `inset` and a hovered row; every `on*` on its container ≥ 4.5:1).

Rules: feature code never writes hex values; it reads `Theme.of(context).colorScheme.*` or `context.tt.*`. Don't add a colour anywhere but the palette — add a role to `TenturaColorPalette` (both modes) and map it.

## Type scale (semantic)

Primary font: **Roboto Flex**, bundled as a variable font. Text styles set the
weight axis to the role weight and the width axis to 100. Use `TenturaText.*`
helpers and `ThemeData.textTheme` roles. Feature and shared UI must use those
roles for font sizes.

| Role | TextTheme / TenturaText | Size / line height | Weight |
| --- | --- | --- | --- |
| Display | `displayLarge`, `displayMedium` | 57/64, 45/52 | 400 |
| Page title | `displaySmall` / `pageTitle(context)` | 36/40 compact, 44/48 regular and expanded | 700 |
| Sheet and onboarding titles | `headlineLarge`, `headlineMedium` | 32/40, 28/36 | 650 |
| Detail title | `headlineSmall` / `detailTitle(context)` | 28/34 compact, 36/42 regular and expanded | 650 |
| Section title | `titleLarge` / `sectionTitle` | 20/26 | 650 |
| Card title | `titleMedium` / `cardTitle` | 18/24 | 600 |
| Row title | `titleSmall` | 16/22 | 600 |
| Lead paragraph | `bodyLarge` | 18/26 | 400 |
| Body | `bodyMedium` / `body` | 16/24 | 400 |
| Metadata and status | `bodySmall` / `meta`, `status` | 14/20 | 400 |
| Actions and tabs | `labelLarge` / `command`, `tabLabel` | 14/20 | 600 for actions and selected tabs, 500 for inactive tabs |
| Counters, tags and navigation | `labelMedium` | 12/16 | 600 |
| Eyebrow | `labelSmall` / `eyebrow` | 12/16 with 0.5 tracking | 650 |

The font subset can be regenerated with `scripts/subset_roboto_flex.sh` and the
font and license from the [pinned Google Fonts revision](https://github.com/google/fonts/tree/ea38d571f5afd617cab890d5e86377c75ced3e99/ofl/robotoflex).

For **tabular numerals** (timers, counts): `TenturaText.withTabular(style)`.

## Breakpoints & WindowClass

Width drives layout density and the page and detail title sizes:


| WindowClass | Width (logical px) | Behavior |
|-------------|-------------------|----------|
| `compact` | &lt; 600 | Phone; smallest density tokens |
| `regular` | 600 ≤ *w* &lt; 840 | Tablet / narrow desktop; medium tokens (same class at width 839.5, etc.) |
| `expanded` | ≥ 840 | Wide desktop; largest density tokens, `contentMaxWidth` cap |


`TenturaResponsiveScope` selects the `TenturaTokens` preset per class. Use `TenturaText.pageTitle` and `detailTitle` for the responsive title sizes. The remaining type roles use a fixed scale.

On **regular** and **expanded**, tab and standalone route bodies use [`TenturaContentColumn`](../packages/client/lib/design_system/tentura_responsive_scope.dart) to center content at `contentMaxWidth` **720** logical px in both classes. Requests, Posts, Activity and People stand in one column of `TenturaSpacing.requestsColumnMaxWidth` (**560**): no card grid and no side pane inside a card, because wider cards are hard to read; a decision and its content-sized, end-aligned button stand under the card's text at every width. On **expanded**, where the content area has room for it, the header of each of these screens becomes a filter pane left of the column (`TenturaFilterPaneLayout`; `filterPaneWidth` **240**, down to `filterPaneMinWidth` **192**, 24 px gap): title, the summary of the chosen filter and setup action, the filters as rows (`TenturaFilterPaneRows`), sorting and scope as radios, no filter behind a menu. The cards stay centred in the content area right of the rail at every width: when the gutter is too narrow for the pane they give up their own width, down to `filterPaneContentMinWidth` **480**, and the pane stays 8 px off the rail. The pane sits against them in the left gutter, the right gutter stays empty; the pane scrolls on its own. The body around the pane has no side padding (`TenturaFilterPaneLayout.screenPadding`): its rows bring their own. Narrower, the same header stands above the cards. **Compact** has no cap (`TenturaContentColumn` is a no-op). Room chat uses [`TenturaChatColumn`](../packages/client/lib/design_system/tentura_responsive_scope.dart): it stays full-panel below `chatWideWidth` **840** and centers list/composer content at `chatColumnMaxWidth` **720** once the chat panel is wide. [`TenturaResponsiveScope`](../packages/client/lib/design_system/tentura_responsive_scope.dart) at the app root applies token density only — it does **not** cap layout width globally (avoids clipping the nav rail or graph canvas).

### Full-bleed routes

Some surfaces must use the **full viewport width**, not the centered column:

| Surface | Route / widget |
|---------|----------------|
| Graph canvas | [`graph_screen.dart`](../packages/client/lib/features/graph/ui/screen/graph_screen.dart), [`forwards_graph_screen.dart`](../packages/client/lib/features/graph/ui/screen/forwards_graph_screen.dart) |
| Beacon room (chat) | Full-panel on compact/regular; centered wide chat column at ≥840 via [`TenturaChatColumn`](../packages/client/lib/design_system/tentura_responsive_scope.dart) |

[`TenturaFullBleed`](../packages/client/lib/design_system/tentura_responsive_scope.dart) remains available for graph routes; it is currently a pass-through when the app root is already full width.

**Content-column routes (regular / expanded):** home tab bodies ([`home_screen.dart`](../packages/client/lib/features/home/ui/screen/home_screen.dart)), beacon operational detail, forward beacon picker ([`forward_beacon_screen.dart`](../packages/client/lib/features/forward/ui/screen/forward_beacon_screen.dart)), credentials ([`credentials_screen.dart`](../packages/client/lib/features/credentials/ui/screen/credentials_screen.dart)).

## Adaptive layout rules

Drive layout from **logical width** (or parent `constraints.maxWidth`), not device type or orientation.

| Do | Don’t |
|----|--------|
| `LayoutBuilder` + `windowClassForWidth(constraints.maxWidth)` | `OrientationBuilder`, `MediaQuery.orientationOf` for shell/layout |
| `context.windowClass` / `context.tt` for density | `isTablet` / `isPhone` / `Platform.is*` for layout branching |
| `Expanded` / `Flexible` / `CustomScrollView` for lists and rows | `ListView(shrinkWrap: true)` inside unbounded `Column` without `Expanded` |
| `ListView.builder` / `GridView.builder` for dynamic lists | Spread `...items.map(...)` into static `ListView` children |

When a widget sits inside a sliver or grid, prefer **`windowClassForWidth(constraints.crossAxisExtent)`** (or the relevant constraint axis), not viewport `MediaQuery` width — the parent may be narrower than the window.

### Home shell (main tabs)

[`HomeScreen`](../packages/client/lib/features/home/ui/screen/home_screen.dart) switches navigation chrome at the same **600** px breakpoint as `WindowClass.regular`:

| WindowClass | Navigation |
|-------------|------------|
| `compact` | Bottom [`NavigationBar`](https://api.flutter.dev/flutter/material/NavigationBar-class.html) |
| `regular` | [`NavigationRail`](https://api.flutter.dev/flutter/material/NavigationRail-class.html) (labels below icons) |
| `expanded` | `NavigationRail` with `extended: true` (labels beside icons) |

Implementation uses `AutoTabsRouter` (not `AutoTabsScaffold`) so one tab router drives both layouts. Tab reselect behavior and [`HomeBottomNavListener`](../packages/client/lib/features/home/ui/widget/home_bottom_nav_listener.dart) wrap nav in both modes. Tab content is wrapped in [`TenturaContentColumn`](../packages/client/lib/design_system/tentura_responsive_scope.dart) (no-op on `compact`).

### Expanded-window flows (≥ 600 px)

These flows keep a **single-pane / bottom-sheet** UX on compact and add a wider layout on regular/expanded:

| Flow | Compact | Regular / expanded |
|------|---------|-------------------|
| Forward recipients | The search field and a «Tags» button that opens all tags over the whole screen (`showForwardTagsDialog`), as on any low window; the send form is a sheet | A panel left of the people, like the filters of a shop: search, tags as chips (`ForwardTagCloud`), invite, «Already in the chain», then the send form in a card (`ForwardSendForm`, `ForwardSendFormLayout`). The columns are 360 + 32 + 560 px, centred together. The list's first header has a set height (`_headerHeight`): with a tag or the chain on, it names them in the same place, so the people below do not move. Under 840 px of height the chips become the «Tags» button, whose dialog is then not full-screen. From 600 px of panel height (scaled with the text) only the picked people scroll, and the form keeps room for two of them; on a lower window or with large text the panel scrolls and the send button stays pinned. The people's checkboxes come before the avatars, under a checkbox of the whole section (`ForwardRowCheckbox`) |
| Forward to one person | `/forward-person/:id` is a dialog route over the person's page (`PersonForwardPage`): full screen, the send button across the width | A dialog 480 px wide, at most 80 % of the height; Cancel and Send at the bottom right. Only the Requests scroll |
| Post and Request composers | One column: the text, then the settings; «Next» in the bottom bar. A Post's lifetime opens in a sheet | From 968 px two columns inside `composerContentMaxWidth` 1000 (`ComposerColumns`, `ComposerPanes`): the text and attachments on the left; the settings, their warnings and «Next» on the right, with the lifetime choice inline |
| Connect | `showModalBottomSheet` | Centered `Dialog` ([`connect_bottom_sheet.dart`](../packages/client/lib/features/connect/ui/widget/connect_bottom_sheet.dart)) |
| Beacon create images | Gallery on Info tab (`ImageTab` body in sheet on compact/regular, inline on expanded) | 2- / 3-column grid ([`image_tab.dart`](../packages/client/lib/features/beacon_create/ui/widget/image_tab.dart)); not a top-level TabBar tab |
| Beacon definition media | Fixed-height band | Taller band + max-width centering ([`beacon_definition_body.dart`](../packages/client/lib/features/beacon_view/ui/widget/beacon_definition_body.dart)) |
| Graph | Full bleed + pan/zoom | Optional side rail controls ([`graph_body.dart`](../packages/client/lib/features/graph/ui/widget/graph_body.dart)) |

## Orientation policy

Product goal: **phones stay portrait** when rotated; **tablets and desktop** may use landscape (matches adaptive shell and Android large-screen guidance).

Policy is **split by platform** — do not use `device_info_plus` or user-agent parsing for orientation on web.

### Native app (Android / iOS)

[`orientation_policy_native.dart`](../packages/client/lib/app/platform/orientation_policy_native.dart):

- Applied at startup in `App.runner()` and re-applied on [`didChangeMetrics`](../packages/client/lib/app/platform/lifecycle_handler_native.dart) (foldables / window resize).
- **Lock portrait** when logical **shortest side** &lt; **600** (`kPortraitLockMaxLogicalShortestSide`) — same threshold as `WindowClass.compact`, but uses **shortest side** so a phone held landscape (wide width, short height) stays locked.
- **Unlock all orientations** when shortest side ≥ 600 (tablets).
- **Desktop** (`linux` / `windows` / `macos` native): no lock.

**iOS plist backup:** iPhone [`UISupportedInterfaceOrientations`](../packages/client/ios/Runner/Info.plist) lists **portrait only**; iPad (`~ipad`) keeps all orientations.

**Android:** no `android:screenOrientation` on `MainActivity` — tablet rotation is controlled in Dart only.

Unit tests: [`test/app/orientation_policy_test.dart`](../packages/client/test/app/orientation_policy_test.dart).

### Web / PWA

[`orientation_policy_web.dart`](../packages/client/lib/app/platform/orientation_policy_web.dart) is a **no-op** — Flutter web does not reliably enforce orientation via `SystemChrome`.

| Surface | Mechanism |
|---------|-----------|
| **Installed PWA** (`display: standalone`) | [`manifest.json`](../packages/client/web/manifest.json) → `"orientation": "portrait-primary"` |
| **Mobile browser tab** (not installed) | Browser controls rotation; responsive layout must tolerate landscape |
| **Desktop web** | No orientation lock; `WindowClass` + rail layout apply |

After changing `manifest.json` orientation, users may need to **re-install** the PWA to pick up the new manifest.

### Nothing jumps

Content the user is looking at must not move by itself. Nothing may suddenly appear above or before it: no filter, chip, banner, notice or late block.

1. Load what decides the layout behind the first-load gate (`TenturaFirstLoadGate`), before the screen is shown.
2. Otherwise reserve the slot. The typing line of a chat has its place in the padding under the last message; the Requests header keeps the same one-line summary for every filter, so the filters never shift; a card's counter has a fixed place.
3. If the height is not known, keep the block's slot in the tree with [`TenturaAnimatedHeight`](../packages/client/lib/design_system/components/tentura_animated_height.dart) (empty child while there is nothing): the shift takes 180 ms, or none under reduced motion.
4. An order that depends on the viewer's role is chosen when the screen opens and kept for the visit.

## Hard floors

- **Metadata / secondary readable text:** minimum **14** logical px (`bodySmall`).
- **Body:** minimum **16** (`bodyMedium` / `body`).
- **Action labels:** minimum **14** (`labelLarge`).
- **12** is allowed only through `labelMedium` and `labelSmall` for counters,
  tags, navigation labels, and eyebrows.
- **Banned** in `packages/client/lib/features/**` and `packages/client/lib/ui/**`: literal font sizes **8, 10, 11, 12** (use semantic roles instead).

Do **not** scale the whole UI proportionally from screen width (no `fontSize: 14 * (width / 390)`).

**Compact width:** reflow actions (e.g. second row for tertiary) and use ellipsis on tabs — do **not** visually shrink tab or action text with `FittedBox` / proportional font hacks.

### Metadata roles outside Field and Graph

| Content | Role |
|---|---|
| Profile secondary identity, Forward tag hint, draft attribution, departure and thread status | `meta` / `bodySmall` (14); muted unless the status carries a tone |
| Discussion author, reply preview, time, edited mark, lifecycle label and time | `bodySmall` (14). Use the same role and text scaler when measuring the bubble and painting it. |
| Thread, poll, composer, unread, gallery and people counts; chart ticks and overflow counts | Compact numeric `labelSmall`. Measure the thread count independently of its timestamp. |
| Parent and preview kickers, review, plan and discussion eyebrows, matrix headings, pause chip | `eyebrow` or `labelSmall`, not a substitute for readable descriptions |

`labelSmall` defaults to `onSurfaceVariant`; use the corresponding foreground
on coloured containers. Do not reapply a blanket body colour to the text theme.

## Beacon detail — type hierarchy

On **Beacon view** (`features/beacon_view`), tabs are **Overview**, **Plan**, **Discussion**, **People**. Keep a clear ladder:

| Element | Role |
|--------|------|
| App bar ([`BeaconViewScreen`](../packages/client/lib/features/beacon_view/ui/screen/beacon_view_screen.dart)) | While Overview shows its own title, the bar carries the lifecycle `TenturaStatusPill`. Once that title has scrolled off, and on the other tabs, the bar carries the Request title in `titleLarge` |
| Beacon title (`BeaconDetailHeader`) | By the width of its column: `sectionTitle` (20 / 26) on compact and in a details pane under 480, `headlineSmall` 28 / 34 under 600, `detailTitle` above. The title starts at the content edge. Photos appear in the gallery. On a wide window the top bar names the Request and its status instead (`BeaconViewToolbarTitle`), and what is left of the header stands inside Overview with the gallery after the operational cards |
| Overview order ([`BeaconNowSurface`](../packages/client/lib/features/beacon_view/ui/widget/beacon_now_surface.dart)) | Header and offers awaiting a decision first. Then by role: a finished Request shows its result and the gist, a person who can still offer help the gist, a helper the next step and right after it the gist, the author the whole status card and the gist last. Reach always follows the gist, except for the author. Until the offers, membership, next step and reach are read, one progress card stands in their place and nothing below it. Ending the Request (Close request, and while it wraps up Close & sum up / Close now) is only in ⋮ and the status sheet, never in the body. Blocks stand `cardGap` apart |
| Operational header ([`BeaconOperationalHeaderCard`](../packages/client/lib/features/beacon_view/ui/widget/beacon_operational_header_card.dart)) — STATUS / NOW / YOU / ACT | STATUS & NOW: `TenturaText.status` (14); YOU segment: `bodySmall`; ACT buttons: `labelLarge` (14 / 600) |
| Items tab foldable section titles | `titleSmall` (16 / 600) |
| Items tab coordination **collapsed** summary (accent line under section title) | `TenturaText.status` (14 / 400) |
| Items tab coordination **expanded** diagnosis title | `TenturaText.eyebrow` (12 / 650) |
| Items tab prose (need excerpt, pinned facts, coordination copy) | `bodyMedium` (16 / 400) |
| Metadata (counts, timestamps) | `bodySmall` / `TenturaText.status` (14) |
| People tab card ([`HelpOfferTile`](../packages/client/lib/features/beacon_view/ui/widget/help_offer_tile.dart)) | Avatar, name (`titleSmall`, two lines) and ⋮; one status line with the age; a chosen role as «Role: …». An unset role is not shown. Setting the role, access details, the forward path and «End participation» are in ⋮ |
| Log tab section headers | `titleSmall` — same weight as other section titles |
| Primary / secondary Material buttons (incl. [`CardTriageActionRow`](../packages/client/lib/ui/widget/card_triage_action_row.dart), beacon detail CTAs) | `labelLarge` (14 / 600) via `theme.textTheme.labelLarge` |

## Forward Beacon picker — type hierarchy

On **Forward Beacon** (`features/forward` — `ForwardBeaconPage`, `ForwardRecipientRow`, `ForwardBottomComposer`, `ForwardSendForm`), keep a compact list hierarchy; do not compete with `titleMedium` on every row.

| Element | Role |
|--------|------|
| Screen title (top bar) | `TenturaText.title` / `titleMedium` (18 / 600) — same as other modal-style titles |
| Subtitle (beacon title · lifecycle) | `bodySmall` muted |
| Recipient display name | `titleSmall` (16 / 600), not `title` — use `SelfUserHighlight.nameStyle` with `TenturaText.titleSmall` as base |
| Caption, one line at most | `ForwardRecipientCaptionText`: the status in its `TenturaTone`, then a muted `bodySmall` detail. Absent for a direct contact |
| Notes, pre-approval, who will see | `ForwardSendForm`: a sheet on compact, a panel beside the list where two panes fit. Rows carry no note, except in the Post's «Whom to invite» step |
| Per-recipient + shared note fields | Same tokenized `InputDecoration` (surface, border, `TenturaRadii.cardDense`, `TenturaText.body` for input) |
| Primary Forward CTA | `TenturaText.command` / `OutlinedButton` with height ≥ `context.tt.buttonHeight` |
| Row layout | `ForwardRecipientRow` on `TenturaListRow`, 56 dp minimum. The avatar opens the person card, the rest selects; both targets are 48 dp. A control that does not apply is absent and takes no width. Beside the tools of a wide window (`checkboxFirst`) the checkbox stands before the avatar and keeps its place when absent |

## No global text scaler override

Do **not** wrap the app in `MediaQuery.copyWith(textScaler: TextScaler.noScaling)`. Let Flutter apply system / accessibility text scaling. Design dense cards so they remain usable at **text scale ~1.3** (wrap rows, allow soft wrap, reduce padding via tokens if needed — never shrink semantic type below floors).

## Principles

1. **Information first** — quiet surfaces; no ornamental gradients, heavy shadows, or badge clouds.
2. **Lifecycle status** uses `TenturaStatusPill` only in detail headers. Lists and operational rows use `TenturaStatusText` on the `bodySmall` scale or a plain eyebrow.
3. **Borderless tonal cards** — use `card` on `bg` with a 24 px radius and 16 px padding. Use [`TenturaInsetBox`](../packages/client/lib/design_system/components/tentura_inset_box.dart) for nested content.
4. **Hairlines** — use [`TenturaHairlineDivider`](../packages/client/lib/design_system/components/tentura_hairline_divider.dart) to separate rows within a surface.
5. **Tabs** — use [`TenturaUnderlineTabs`](../packages/client/lib/design_system/components/tentura_underline_tabs.dart) on beacon detail. Tabs are **48 px** tall at standard text size and use **14 px** labels with 20 px line height. Selected labels use weight 600 and `primary`. Inactive labels use weight 500 and `onSurfaceVariant`. The **3 px** primary indicator has rounded top corners and is as wide as the label. The **1 px** divider spans the row and uses the `divider` token. Text-only Request tabs start a new row when the full labels cannot fit side by side. Other text-only tabs use ellipsis when width is tight; scope tabs in fact sheets wrap their labels. When optional **icons** are passed, tabs can drop icons or labels to fit. In a single row, badges do not change slot widths: a count that does not fit beside its label stacks above it instead of overlapping the text. Icon-only tabs keep the label via Tooltip / Semantics and underline the icon.
   - **`compactIconTabs`** — `Set<int>` of tab indices rendered at fixed width (`context.tt.tabCompactWidth`: **56** dp compact, **64** dp regular/expanded) with icon-only cells; badges overlay the icon. Request detail no longer uses it: Now, Chat and People are equal labeled slots (labels fall back to icon-only when they do not fit).
   - **Counts** use `TenturaCountBadge`, neutral for collection sizes, unread for unseen activity, and attention for decisions. Use `TenturaTabCountStyle.plainText` for a collection size shown as a muted tabular number after the label ("Unread 7", "Not yet seen 3"). No parenthesised "(3)".
   - **Tab hit target** — every tab cell has a 48 px minimum interactive height, including icon-only compact cells. Cells can grow for wrapped or scaled text.
6. **Button hierarchy** is themed in `TenturaTheme`. **Filled** = one primary action per card state. Use `TenturaButtonStyles.attention(context)` only inside attention containers and `TenturaButtonStyles.destructive(context)` for destructive filled actions (`onError` on `error`). Use **Filled.tonal** for secondary actions, **Text** for low-emphasis actions, and **Outlined** for a neutral frame with brand ink. All use a stadium shape, `tt.buttonHeight` and `labelLarge`. Disabled filled buttons use neutral grey.
7. **Actions** — [`TenturaTextAction`](../packages/client/lib/design_system/components/tentura_text_action.dart) / [`TenturaCommandButton`](../packages/client/lib/design_system/components/tentura_command_button.dart) for inline and command actions.
8. **Avatars** — unified [`TenturaAvatar`](../packages/client/lib/design_system/components/tentura_avatar.dart) with five buckets via `TenturaAvatarSize`: **big** (`avatarBigSize`, 104 on compact and 120 on wider windows), **medium** (`avatarSize`, list rows / people tab), **compact** (`eventAvatarSize`, Field events), **small** (`metadataAvatarSize`, facepiles / coordination footer), **tiny** (`avatarTinySize`, inline log/timeline). The constructor takes `profile`, `sizeBucket`, and an optional `size` override. Use `showAuthorStar` for the author star, `isSelf` for the viewer halo, and `isOnline` for the presence dot. Set `meritDebugChrome` only on the rating screen to show MeritRank arcs and the eye or mutual-trust mark. Viewer identity is resolved only in [`SelfAwareAvatar`](../packages/client/lib/ui/widget/self_aware_profile_avatar.dart) (never in the DS widget). Facepiles use [`OverlappingPeopleAvatars`](../packages/client/lib/ui/widget/overlapping_people_avatars.dart) with `selfUserId` + `starredProfileId`. Photo-less avatars draw initials on a per-person hue (`TenturaColorPalette.avatarHueFor(userId)`), so a list of people is scannable by colour.
9. **A11y** — min tap targets (e.g. button height from tokens); respect system text scaling.

### Badges and counters

Collection sizes use the **neutral** pair (`neutralCounter` / `onNeutralCounter`) through `TenturaCountBadge.neutral`. Unread dots and counts, including navigation, tabs and the Field map’s high-contrast dots, use **primary**. Use `TenturaUnreadDot` for inline dots and `TenturaCountBadge.unread` for unseen-item totals, with `onPrimary` for the label. Plain Material `Badge` inherits this accent pair from `TenturaTheme`, so anchored markers on navigation, Field controls and the chat jump button do not need a local override. A selected calendar day already filled with primary uses the day’s own ink for its dot. Markers must contrast at least 3:1 against their surface, and count text at least 4.5:1 against its fill.

Use **attention** only for decisions awaiting the viewer, such as Needs you, offers to review, pending offers on the People tab of the viewer’s own Request, and the decision count on the Requests navigation item. Material badges opt in with `TenturaBadgeStyles.attention(context)`; count badges use `TenturaCountBadge.attention`. Error red is reserved for errors and destructive actions and is never used for badges.

### Badge slots

| Slot | Avatars | Field nodes | Graph nodes |
|---|---|---|---|
| top-start | — | Object state (blocked, unavailable, deleted account, or Request status) if present, else trust disc | — |
| top-end | Author star | Primary unread dot | Forwarded on |
| bottom-end | Presence dot, or the chain status of a recipient on Forward | Forward-tree outcome marks | — |
| bottom-start | — | +N count | +N count (anonymous-forwarder count wins over hidden-neighbour count) |
| bottom-centre | — | — | Recipient marker label |

All overlays use `PositionedDirectional` or start/end geometry. Never anchor them with `left` or `right`. Use one badge per slot. Object state takes precedence over the trust disc.

### Updates feed (home tab)

Dense list rows, not cards. Scaffold uses `tt.bg`. Row padding is `tt.listRowPadding`. Headline is the event (`titleSmall`) and reads in full; the Request title and the event copy follow (`bodySmall`). Relative time (`bodySmall` + tabular, `textMuted`) never takes width from the headline on a phone: it is the last line there, and sits on line 1 at its own width from 600 up. An unread headline has the unread dot after its first line (`TenturaUnreadTitle`); separators are `TenturaHairlineDivider`. Search uses `searchBarHeight` / `searchBarRadius`. Tab counts on this screen use `TenturaTabCountStyle.plainText`. Top bar stays `TenturaTopBarTone.surface` so the `--info` “Read all” action keeps contrast.

## Shape, spacing and sizes

All values are logical px. Visual heights for pills and counters are minimums
that grow with text scaling. Interactive controls keep a hit target of at least
48 px.

| Area | Tokens and values |
|---|---|
| Corners | `TenturaRadii.card` 24, `pane` 28, `inset` 16, `thumbnail` 12, `photoInner` 4, `filterChip` / `tag` 8, `pill` / `button` / `avatar` 999. Use `TenturaIdentityTileFrame` for Request identity tiles. |
| Page gutter and card spacing | `screenHPadding` 16 / 24 / 32 by window class. `cardPadding` 16, `cardGap` 12, `sectionGap` 24, `headingGap` and `rowGap` 12. |
| Inline spacing | `iconTextGap` 8, `metaItemGap` and `avatarTextGap` 12, `photoGap` and `topBarToTitle` 4. |
| Buttons and search | `buttonHeight` 40, `buttonHPadding` 24 (`buttonHPaddingCompact` 16), `searchBarHeight` 48. |
| Chips and pills | `filterChipHeight` 32, `tagHeight` 24, `statusPillHeight` 24 with a 6 px dot, `counterPillHeight` and `counterPillMinWidth` 20 with `counterPillHPadding` 6. |
| Navigation | `tabHeight` 48 with a 3 px label-width indicator, `bottomNavHeight` 80, `navIndicatorSize` 56 × 32, `railWidth` 88, `extendedRailWidth` 220, `railFabSize` 56. |
| Top bar | `appBarHeight` 56 compact, 64 regular and expanded. |
| Avatars | `avatarSize` 40 (also in Activity), `eventAvatarSize` 32, `metadataAvatarSize` 24, `avatarTinySize` 18 (20 expanded), `avatarBigSize` 104 compact and 120 wider. Stacks use a 2 px card-coloured ring and 6 px overlap. |
| Media and Request tiles | `thumbnailSize` 64, `categoryTileSize` 44. |
| Requests media slot | `compactMediaSlotSize` 56: the leading slot of Requests list cards (`BeaconRequestPreviewIdentity` with `statusAsEyebrow`). A cropped photo fills the slot. Without a photo, `BeaconIdentityNeutralGlyph` shows the chosen icon or the default campaign icon, centred at `categoryTileSize` 44. Text starts 12 px (`avatarTextGap`) after it, so every card kind shares one content edge. The overflow menu keeps a 48×48 dp target at the top end; the eyebrow clears it, the title’s second line may run underneath, and overdue or flag rows start on the title keyline. List-card footer actions (`TenturaTextAction`) sit on the card’s end edge. A card carries the same facts at every width: status, title, latest message, people, place and tag, next step, then the decision and its button. On compact, archiving a finished Request is in ⋮ only. The unread dot follows the title’s first line (`TenturaUnreadTitle`), the same on Requests, Activity and History; «N new» messages stand at the card’s top end, right before the menu. Child Requests hang on their parent by tree lines (`TenturaTreeItem`), one `screenHPadding` per level. |
| Icons and rows | `iconSize` 24, `controlIconSize` 20, `inlineMetaIconSize` 18, `listRowHeight` 72, `settingRowHeight` 56. |
| Content and panes | `contentMaxWidth` 720 on regular and expanded, uncapped on compact. The Posts list (title, filters, cards, empty state) and an opened Post (text and replies) read as running text: `TenturaReadingScope` caps their column and app bar at `TenturaSpacing.readingMaxWidth` 600. `listPaneWidth` 360. Use available pane width to admit a split. A wide opened Post and Request share one centred frame, `chatPanesMaxWidth` 1008, with the top bar on its edges: the chat (`BeaconChatPane`) leads, a 12 px gap, then the details. In a Request the details open at their minimum, 440, and the handle gives them more; in a Post they are 360. Both split from the same body width, `TenturaSpacing.cardPanesMinWidth`; below it both are one column. A viewer who is not a participant yet gets the Request’s Questions in the same pane; the Questions card then leaves the details. Every chat bubble (text, photo, file, poll, fact, baton) is capped at `chatBubbleMaxWidth` 480, system lines stay centred. |

### Section spacing

Choose one owner for each gap. `TenturaSectionHeader` requires `spacing`:
`SectionSpacing.separated` supplies `sectionGap` before and `headingGap`
after. Use `flushTop` when the parent already supplies the top space (first
heading inside a padded card or list); use `embedded` when the parent owns
both edges, e.g. an accordion with its own tap target. `inset` affects only
the horizontal gutter. `TenturaMenuGroup.section` starts a separated section;
never add another spacer, top padding or `Column.spacing` before it.
`TenturaMenuGroup` without a title is just a surface. Keep inline field
labels and nested subgroup labels local, not full section headings.

### Photo treatment

Use `TenturaPhoto` for tokenized clipping, a 1 px inset `photoHairline` and
the default crop alignment `Alignment(0, -0.4)`. Thumbnails and list collages
cover their frame. Full-screen galleries contain the image. Use `TenturaPhotoCollage`
for 16:9 previews with 4 px gutters and a `+N` tile. Keep media ordering, aspect reservation,
BlurHash, error handling and gallery navigation in the existing media adapters
such as `BeaconImage`.

## Components by role (look here before writing a widget)

Find the role you need, then use or extend the listed widget: a parameter, a slot or a named constructor. Write a new class only when nothing here fits. A thin feature widget that composes one of these and adds behaviour (not a second look) is fine. Paths: `lib/design_system/components/` (DS) and `lib/ui/widget/` (ui).

| Role | Use | Notes |
|---|---|---|
| Screen top bar | `TenturaTopBar` (DS); `TenturaTopBarControl` for actions; `AutoLeadingWithFallback` (ui) for Back | Raw `AppBar` is linted (`use_tentura_top_bar`) |
| Title with filter / trailing control | `TenturaTitleFilterControls` (DS) | Collapses trailing control first |
| Tabs | `TenturaPrimaryTabBar` (top level), `TenturaUnderlineTabs` (in content) (DS) | |
| Card / grouped surface | `TenturaTechCard`, `TenturaTechCardStatic` (DS) | |
| Inset content inside a card | `TenturaInsetBox` (DS) | `.attention` for content inside an attention surface |
| Request card in a list | `BeaconCardShell` + `BeaconCardHeaderRow` / `BeaconRequestPreviewIdentity` (ui) | The forward-to-person tile composes `BeaconCardShell` and `BeaconIdentityTile`. |
| Navigation rows on one surface | `TenturaMenuGroup` + `TenturaMenuTile` (DS) | Settings, profile menus and create details. `leadingIcons: false` for rows without an icon, so the dividers start at the titles. Replaces `CreateDetailsRow` and `_OrientNavRow`. A row with a current value and a menu of choices is `SettingsValueTile` (`features/settings/ui/widget/settings_value_tile.dart`). |
| Parent reference | `BeaconParentLinkRow` (ui) | `BeaconLineageParentLink` and `BeaconHierarchyParentLink` supply data/navigation; replaces hierarchy’s `_AvailableRow` and `_UnavailableRow`. |
| Person | `TenturaListRow.person` (DS) | Medium avatar (40), `avatarTextGap`, inherited `titleSmall` name, screen gutter (card inset inside cards), `rowGap` vertically. Compact lists may use `iconTextGap` vertically. Keep the name flexible beside trailing actions. |
| Plain list row | `TenturaListRow` (DS) | Default `bodyMedium`, optional leading, secondary text, trailing controls, focus node and selection. `ForwardRecipientRow` adapts it for recipients. An accepted invite is a compact history entry with a small avatar, not a directory row. |
| Narrow a list of people by tags | `ForwardTagCloud` (forward); behind `ForwardTagsButton` on compact and low windows | Draws the options of `PeopleTagFilterOptions`, which loads the viewer's own and automatic tags |
| All tags at once | `AllTagsView` (people_tags) | Title, «Clear all» / «Select all», the caller's chips, «Manage tags». A sheet on the Field; with `onDone` it fills the screen and pins «Done» |
| Closure person row and bookmark | `ClosurePersonRow`, `ClosureBookmarkToggle` (closure) | Replaces `_PersonRow` (closure helper) and `_MarkRow` (closure result); `ClosureMemberRow` also shares the bookmark toggle. |
| Section header | `TenturaSectionHeader` (DS) | Optional count, subtitle, trailing action, and responsive gutter; with `onToggle` the whole header opens and closes its section. Replaces `PlanDayHeader`, `LineageForwardSectionHeader` and the `_SectionHeader` copies in notification settings and shared Requests. |
| Receipt feed day heading | `UpdatesFeedDayHeader` (Updates and Activity) | Localizes the calendar day and uses `TenturaSectionHeader` for layout and heading semantics. |
| Count badge | `TenturaCountBadge` (DS) | |
| Icon disc on an avatar | `TenturaAvatarBadge` (DS) | Decorative; the text beside the avatar says the same. `TenturaBadgeDisc` is the disc alone |
| Inline notice | `TenturaNotice` (DS) | Plain, `.card`, `.inset` or `.bar`. `ClosedRequestBanner`, `RequestAccessReasonBanner` and `DeclinedOfferNotice` adapt it. Retired: `_UnreachableBanner`, `_AvailabilityPausedBanner`, `_Notice` (Post invite step), `_GroupErrorRow`, `_WithdrawalNotice`, `_ComposerUnsentNotice`, `_RealtimeOfflineBanner` and `_RealtimeBackOnlineBanner`. |
| Room timeline system notice | `RoomSystemLine` (beacon threads) | Replaces `_CenteredSystemNotice`. `_CenteredLinkNotice`, `_CenteredTimelineBar` and `_FactSystemLine` keep their feature content/actions. |
| Status line / lifecycle | `TenturaStatusText`, `TenturaStatusLine`, `TenturaStatusPill` (DS) | Use the status pill variant in detail headers. Profile retired `BeaconCardPill` and merged lifecycle into the Shared Requests meta line. |
| Other person’s availability | `OtherProfileAvailabilityLine` (ui) | Replaces both `_OtherProfileAvailabilityLine` copies (profile and Field person panel). Open availability takes no space. |
| Read-only tonal chip | `TenturaToneChip` (DS) | Compact label with optional icon and outline. Replaces `TenturaRelationChip` and `_LineageMemoryBadge`. |
| Lifetime | `TenturaLifetimePill`, `TenturaLifetimeBar` (DS) | Both render the snapshot from `PostLifetimeTicker.state` |
| Fact in a list | `FactTile` (`features/beacon_threads/ui/widget/fact_tile.dart`) | Shared by the fact picker scopes and «My facts»: thumbnail, ★, ⋮ menu, unavailable state |
| Room file attachment chips | `RoomFileAttachmentChips` (`features/beacon_threads/ui/widget/room_attachment_widgets.dart`) | Shared by message bubbles and pinned attachments; the filename ellipsizes before the size. |
| Home-tab banner | `ShellBannerSlot` (ui) | The empty state of a tab root shows it after its main action (`TenturaEmptyState.footer`). A tab with content has no banner; Settings keeps the permanent entry. |
| Notification setup | `TenturaSetupChip` (DS) | The caller supplies the action |
| Muted meta line / type label | `TenturaMetaText`, `TenturaTypeLabel` (DS) | |
| Icon + text item, icon-lead info rows | `BeaconCardMetaItem` (ui); `BeaconHudIconRow`, `BeaconHudMetadataTable`, `HudLabeledMultiline` (ui) | |
| "Open the full list" summary row | `TenturaAttentionSummaryRow` (DS) | |
| Empty / caught-up / error / first load | `TenturaEmptyState` (DS); `CaughtUpPanel`, `ScreenLoadErrorPanel`, `TenturaFirstLoadGate`, `FirstLoadStatusPanel` (ui) | `TenturaEmptyState` replaces `_PlanEmpty`, `_AcceptedEmptyState` and `PendingInvitesEmptyState`. Use `ScreenLoadErrorPanel` for classified screen load failures and retry. |
| Progress | `TenturaCircularProgress` (DS); `TenturaTopBar.loadingBar`, `LinearPiActive` (ui) | Raw `CircularProgressIndicator` is linted |
| Divider | `TenturaHairlineDivider`, `TenturaVerticalHairline` (DS) | |
| Avatar | `TenturaAvatar` (DS); `SelfAwareAvatar`, `PresenceAvatar` (ui); `PrivatePersonAvatar` (phantoms) | Profiles go through `SelfAwareAvatar`; Field placeholder avatars use `PrivatePersonAvatar.phantom` (photo, emoji, then initials). `buildForwardPersonAvatar` (forward) picks between the two for a recipient and draws the dashed `ConstellationTemporaryOutline` around a person without an account |
| Face pile | `TenturaAvatarStack` (DS); `OverlappingPeopleAvatars` (ui, presence and author markers); `BeaconInvolvedPeopleFacePile` (ui, author + helpers) | The stack replaces `CompactForwarderAvatars` and `_ReactorAvatarStrip`; the involved-people adapter replaces `_PreviewFacePile`. |
| Request identity tile | `BeaconIdentityTile` (ui) on `TenturaIdentityTileFrame` (DS) | |
| Images | `TenturaPhoto`, `TenturaPhotoCollage` (DS); `BeaconImage`, `BeaconImageGallery`, `BeaconGalleryViewer` (ui) | Use `TenturaPhoto` for fact thumbnails and the media adapters for Request loading and gallery navigation. |
| Person tags | `PersonTagChip`, `AutoTagChip`, `TagGlyph` (DS) | `large` for a chip that is a control of the screen; `PersonTagChipAppearance.field` shows the tag's colour. Tag filters draw an option with `PeopleTagFilterChip`. |
| Statement with its actions | `ManagedStatementCard` (statement) | Used by both lists of the Statements page and by the review, response and feedback cards of Activity (the last with a `TenturaAvatarStack` of `people`), on `TenturaTechCardStatic`; the caller supplies the actions. |
| Report action in a statement sheet | `StatementReportAction` (statement) | The action, its failure and its confirmation. Shared by the statement sheet of a profile and the review and response sheets of Activity. |
| Linked Request in a statement sheet | `StatementRequestLink` (statement) | Heading and link. Shared by the statement sheet of a profile and the review in Activity. |
| Review of a statement | `StatementReviewSteps` (statement) | The full wording with both decisions, the note editor and the confirmation, inside the Activity sheet. |
| Buttons and actions | `TenturaTextAction`, `TenturaCommandButton`, `TenturaActionGroup` (DS); `CardTriageActionRow`, `TenturaInfoHintButton`, `OneNodeButton` (ui) | Inline text actions in rows and cards use `TenturaTextAction` (it aligns with body text); dialogs and sheet footers use the themed `TextButton` / `TenturaSheetActions`. On wide windows buttons are as wide as their label (`tenturaActionsFill`); they stretch only on a phone and in a pane of at most 360 px. `TenturaActionGroup` lays out the commands of a card or panel by this rule |
| Menus that are not routes (`MenuAnchor`) | `TenturaMenuAnchor` (DS) | Never a bare `MenuAnchor`: browser and system Back must close the menu. Popup menus and sheets get this without extra code |
| Row dismiss action | `TenturaDismissButton` (DS) | 48 dp target with a single spoken label and an optional focus node. Replaces `_DismissControl` (mini-card and tombstone) and `_ActivityDismissControl`. |
| Unread activity marker | `TenturaUnreadTitle` (DS); `TenturaUnreadDot` (DS) inside it and on the Field list | The title with the dot right after its first line. The dot’s place is kept when it is out, so reading does not wrap the title anew. Never put the dot on an avatar or at a card’s corner. |
| Activity row | `ActivityRow` + `ActivityRowMeta` (inbox) | Every kind of row in Activity: 40 px avatar, title, «age · detail» in the text column, × or ⋮ in one end column. A card adds its frame around it, not its own columns. |
| Items that hang on one another | `TenturaTreeItem`, `TenturaTreePosition` (DS) | Lines of a file tree (├, └ and the trunks above) between cards; the gap above an item belongs to it, so the list has no separators. |
| Last step before sending to several people | `ForwardSendForm` (forward) | Recipients with a note each, shared note, send button. Changes go to `ForwardCubit` at once, so it needs no `TenturaSheetDismissGuard` |
| Links to pass on after sending | `showForwardHandoverLinks` (forward) | One row per person without an account: tap opens `ShareCodeDialog`, the button copies |
| Bottom sheet / side sheet | `showTenturaAdaptiveSheet` + `TenturaSheetActions` footer, `TenturaSheetDismissGuard`, `TenturaSheetSnackBarHost`, `UnfocusSheetBody` | Not `showModalBottomSheet`. A dialog on a wide window is at most `TenturaSpacing.dialogMaxWidth` (560) wide; pass `maxWidth` only for tables, two panes or graphs. `TenturaSheetActions` puts Cancel and the main button at its bottom end |
| Sheet header | `TenturaSheetHeader` (DS) | Accessible title, optional subtitle and leading widget, and a close action |
| Sheet body | `TenturaSheetBody` (DS) | Keyboard inset, scrolling content, and footer placement |
| Modal keyboard behavior | `TenturaModalKeyboard` (DS) | Shared by adaptive sheets, confirmations and inline person panels; the surface still owns layout. |
| Confirmation | `TenturaConfirmDialog.show` (DS) | Replaces `BeaconCloseConfirmDialog`, `BeaconPublishDialog`, `ContextRemoveDialog`, `InvitationRemoveDialog`, `MyProfileDeleteDialog` and `FriendRemoveDialog`. `BeaconDeleteDialog` keeps only its blocked explanation. |
| Search input | `TenturaSearchField` (DS) | Replaces `UpdatesFeedSearchField`. Includes Clear and filters on committed text; Field map/list keep their search geometry (D4). |
| Text prompt | `TenturaTextPromptDialog.show<T>` (DS) | Owns validation, asynchronous actions and inline errors. Replaces the `RenameContactDialog`, `ContextAddDialog`, `InvitationAddresseeDialog` and `_InboxNoteDialog` widget classes; callers own the action. |
| Popup / overflow menu | `showAnchoredPopupMenu` / `showPointerPopupMenu` (ui) and `TenturaMenuItemLabel` (DS) | Compact width opens the same entries in a bottom sheet (`TenturaSheetHeader` / `TenturaSheetBody`) with rows of 48, so a long menu fits a small phone; wider layouts keep an anchored popup. Long-press on touch uses the sheet at compact width; mouse secondary tap keeps the pointer popup. Prefer `IconButton` + these helpers over raw `PopupMenuButton` on phones. |
| Layouts | `TenturaContentColumn` (DS scope), `TenturaFilterPaneLayout` with `TenturaFilterPane` (a list with its filters on the left; Activity’s sub-pages use it through `ActivityArchiveScaffold`), `TenturaListDetailLayout`, `TenturaSupportingPaneLayout` (DS); `AccordionExpansionGroup` / `AccordionExpansionTile` (ui). Settings use ordinary navigation at every width: a page opens in place of the list, with Back, its content in a `TenturaContentColumn` |
| Late content | `TenturaAnimatedHeight`, `TenturaMenuSwitch` (DS) | What the reader looks at never jumps. Reserve the slot of a block whose height is known (`TenturaMenuSwitch` keeps the room of a loading switch); otherwise wrap the block in `TenturaAnimatedHeight`, which changes at once under reduced motion. |
| Chat surface | `BasicChatBody`, `BeaconRoomComposer` (ui) | Request Discussion and Post Replies share them |
| Area behind bubbles | `TenturaChatBackground`, chosen by `TenturaChatBackgroundScope` (DS) | `BasicChatBody` puts it across the whole pane behind the messages; header, jump button and composer stay on the page surface. Small text placed straight on it needs a `card` pill, as the date and typing lines have |
| Swatch choice (colour, pattern) | `TenturaSwatchButton` (DS) | 48 dp target, spoken label and selected state. Tag editor and Settings > Chat background |
| Settings row with its current value | `SettingsValueTile`, or `SettingsValueRow` when the choices need a page (settings) | Language, theme, chat background |
| Relative time, show more, highlight | `RelativeTimestampTicker`, `ShowMoreText`, `FocusFlashHighlight` (ui); `TenturaChangeHighlight` (DS) | |
| Trust toggle / explanation | `TrustToggleLine`, `showTrustInfoSheet` (ui) | |
| Horizontally scrolled row | `TenturaEdgeFadedRow` (DS) | |
| Invitation decision card | `ActivityInviteCard` (inbox) | Shared by Activity and `BeaconMyInviteBanner`, replacing the latter’s private `_Banner`. `_PinnedInviteCard` binds pinned Activity data; Request detail uses the unframed variant. |
| Field preview and hidden sheets | `ConstellationPreviewSheetFrame`, `FieldHiddenItemsSheetFrame` and `HiddenItemRow` (constellation) | Share the Post/Request preview frame and the Field/phantom hidden-list layout and Show action. |
| Undo snackbar | `showUndoSnackBar`, `resolveSnackBarMessenger` (ui) | Replaces `_HistoryUndoBanner`. Inside an adaptive sheet, provide the sheet’s snackbar host. |
| Avatar ring | `TenturaAvatarRing` (DS); `TenturaAvatar.isSelf` for the self avatar | Replaces `_SelfHalo`, `_FocusRing`, `_OriginRing` and `_HelpOffererRing`. `_AvatarRinged` uses `TenturaAvatar` instead. |
| Removable attachment thumbnail | `PendingAttachmentPreview` (ui) | Use the image slot with `TenturaPhoto` for fact thumbnails; replaces `_ExistingThumb`, `_PendingThumb` and `_RemovableThumb`. |
| Full-screen image gallery | `TenturaFullscreenImageViewer` (ui) | Replaces `RoomAttachmentFullscreenGallery`. Room and Request media use the shared viewer with caller-supplied image descriptions. |
| Retired without a replacement (unused) | — | `ThreadDetailColumnChrome`, `BeaconCardPillReadOnly`, `ConstellationRequestLabel`, `ActivityWatchingDigestRow` and `BeaconCardCategoryMeta`. |

When a theme or consolidation change adds, renames or retires a component, update this table in the same change.

[DSC-47 close note](plans/redesign-b2-ds-consolidation-close.md) records the widget declaration changes across the epic.

### Judge: reuse review

For the Alloy judge, on beads whose diff touches client UI. The project memory `0-judge-reuse-review` points here.

1. **What to check.** List every Widget class the diff adds, public or private `_X`. Also list every hand-built block that plays a role from the table above: a row, a header with a count, an empty state, a dialog, a sheet header or actions, a badge, an avatar or face pile, a notice, an inline text action.
2. **Where to look.** For each item, find its role in the table. Then grep `packages/client/lib` for existing classes with the same role suffix: in `design_system/`, in `ui/widget/` and in the same feature.
3. **When to retry.** If an existing widget fits, or would fit with one added parameter, slot or named constructor, the bead is not done. Answer retry and name the widget to use or extend, and the file to delete or fold. Treat code the same way when it copies something already in the repo, or repeats itself inside the diff: a second helper doing the same job, a block pasted twice.
4. **What is allowed.** A new class is fine when nothing fits and it is built from design-system primitives. A class that only composes a design-system component and adds behaviour is also fine.
5. **Limit.** Retry only when you can name the existing code. Taste, naming and layout preferences are not grounds for retry.

## Sheet anatomy

Open the sheet with `showTenturaAdaptiveSheet`. The route owns the safe area
and height cap. Use `TenturaSheetHeader` for the title and close action. Its
default close calls `Navigator.maybePop` so a `TenturaSheetDismissGuard` around
the body can confirm discarding edits.

`TenturaSheetBody` applies the keyboard inset and content padding. It keeps
the header above the viewport and scrolls a box child in that viewport.
For sliver content, use `TenturaSheetBody.sliver` and insert the sliver
supplied to `scrollViewBuilder` into the caller's `CustomScrollView`.
Use the default `pinned` footer mode for decision actions such as
`TenturaSheetActions`. A `scrolling` footer follows the last content item
inside the same viewport.

On regular and expanded windows the sheet is a dialog at most
`TenturaSpacing.dialogMaxWidth` 560 wide; pass `maxWidth` only when the content
needs another width. `TenturaConfirmDialog` has the same limit.

A sheet opened from a home-tab root passes `useRootNavigator: true`; otherwise
the compact bottom bar covers its bottom edge. Under a drag handle
`TenturaSheetHeader` adds no top gap of its own.

## Top app bar

Use [`TenturaTopBar`](../packages/client/lib/design_system/components/tentura_top_bar.dart) for every normal feature/shared UI top bar. It owns the Material 3 app-bar chrome, token-driven height (`tt.appBarHeight`: 56 compact, 64 regular/expanded), title spacing, surface tint, progress strip, and content-column alignment. Multiline titles can provide a larger minimum toolbar height based on their text metrics. Raw `AppBar` / `SliverAppBar` are reserved for immersive overlays that intentionally draw over camera, map, or media content.

Tone policy:

- Every top bar paints on the **surface** colour (`colorScheme.surface`) with `onSurface` ink; brand colour is reserved for actions and selection (UI review #195).
- `TenturaTopBarTone.primary`: marks the home-tab roots (MyWork, Inbox, Friends, Profile). Same colours as `surface`; it records intent. `TenturaPrimaryTabBar` draws brand-coloured selection on that surface.
- `TenturaTopBarTone.surface`: pushed/standalone screens and dialogs.
- Pushed screens use `AutoLeadingWithFallback(fallbackPath: …)` so a deep-linked / refreshed page still has a back button.
- Immersive exceptions: QR scanner, map picker, gallery/image viewers, room attachment gallery.

Alignment policy:

- `TenturaTopBarAlignment.content` is the default. Bar background spans the pane; the internal `[leading] [title] [actions]` row aligns to the same horizontal geometry as body content (`screenHPadding` + `TenturaContentColumn`).
- `TenturaTopBarAlignment.fullWidth` is for full-bleed canvases such as graph and rating scatter screens.
- Multi-pane screens keep the bar on the edges of the panes: a wide Request and Post pass the panes’ width as `contentMaxWidth`; other panes use the `row:` escape hatch and the same pane-width helper as the body.

Rules:

- Pass leading explicitly on pushed screens. The primitive disables implicit leading so tab roots never reserve hidden back-button width.
- Use `progress: TenturaTopBar.loadingBar(context, isLoading, tone: ...)` instead of `bottom: PreferredSize(... LinearPiActive ...)`; the 4dp slot is reserved while idle.
- Use `bottom:` only for real bottom widgets such as `TabBar`; it receives the same content alignment wrapper.
- Use `TenturaPrimaryTabBar` for on-primary home-tab tabs.

## Do / don’t (operational areas)


| Do                                               | Don’t                                                                                                                      |
| ------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------- |
| `context.tt` + `TenturaText` / `theme.textTheme` | `Color(0x…)`, `Colors.*` (except e.g. `Colors.transparent` where needed) in `beacon_view`, `my_work`, `inbox` feature code |
| `TenturaTechCard` for record rows                | Ad-hoc `TextStyle(fontSize: …)` in those folders                                                                           |
| `TenturaStatusText` in rows and `TenturaStatusPill` in detail headers | Material `Chip` / `Badge` / `SegmentedButton` in `beacon_view` operational UI |
| `context.tt` gaps/padding (`rowGap`, `cardGap`, `tightGap`, …) + `tt.cardRadius` / `TenturaRadii.*` | `EdgeInsets.only(top: 6)` / `BorderRadius.circular(12)` and other raw-number insets/radii in **all** `features/**` and `ui/**` |


Custom lint: `no_operational_raw_color`, `no_operational_raw_text_style`, `no_operational_pill_widgets_in_beacon_view` in [`packages/tentura_lints`](../packages/tentura_lints); plus `no_inline_font_size`, `no_raw_edge_insets`, `no_raw_border_radius`, and `use_tentura_top_bar` for `features/**` and `ui/**` (design-system files, tests, and immersive overlay allowlist are exempt). If a spacing/radius token is missing, add it to `tentura_spacing.dart` + `tentura_tokens.dart` (or `tentura_radii.dart`) first — e.g. `tightGap` (2px hairline nudge between stacked metadata lines). The `material-3-flutter` agent skill summarizes this workflow.

## Web viewport

`packages/client/web/index.html` must use `width=device-width, initial-scale=1.0`, `viewport-fit=cover`. Do **not** set `maximum-scale=1` or `user-scalable=no` (hurts accessibility and zoom).

**PWA:** `manifest.json` sets `"display": "standalone"` and `"orientation": "portrait-primary"` for installed mobile apps. See [Orientation policy](#orientation-policy) above.

If the design doc and code disagree, update the doc after confirming product intent.
