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

Every colour lives in **one file**: [`tentura_colors.dart`](../packages/client/lib/design_system/tentura_colors.dart). `TenturaColorPalette` names ~30 roles; `TenturaColorPalette.light` and `.dark` give their values. Everything else is derived:

```
TenturaColorPalette.light / .dark
  ├─ toColorScheme()            → Material ColorScheme (every role mapped, no fromSeed)
  ├─ TenturaTokens.fromPalette  → context.tt.bg / surface / text* / info / good / warn / danger …
  ├─ .capabilities              → TenturaCapabilityColors (capability-group tints)
  └─ .avatarHues                → initials-avatar colours (avatarHueFor(userId))
```

| Palette role | ColorScheme role(s) | Used for |
|---|---|---|
| `brand` / `onBrand` | `primary`, `secondary` / `onPrimary` | filled buttons, links, selection, focus, counts, **info** tone (`tt.info`) |
| `brandContainer` / `onBrandContainer` | `primaryContainer`, `secondaryContainer` | tonal buttons, nav indicator, selected chips/segments, outgoing chat bubble |
| `brandBorder` | `inversePrimary`, `primaryFixedDim` | "mine" outlines (`tt.skyBorder`) |
| `bg` | `surface` | scaffold, top bars |
| `surface` | `surfaceContainer*` (lowest…default) | cards, sheets, dialogs, nav bar, incoming chat bubble |
| `surfaceSunken` / `surfaceSunkenStrong` | `surfaceContainerHigh` / `…Highest` | inputs, composer, tracks, recessed fills |
| `border` / `borderSubtle` / `borderStrong` | `outline` / — / `outlineVariant` | card borders / in-card dividers / outlined-button frames |
| `text` / `textMuted` / `textFaint` | `onSurface` / `onSurfaceVariant` / — | text tiers |
| `good` (+container) | `tertiary*` | positive outcome only (enough help, useful) |
| `warn` (+container) | — | needs attention |
| `danger` (+container) | `error*` | errors and destructive actions only |

### Re-theming

1. Open `tentura_colors.dart`.
2. Edit the values in `light` and/or `dark` — e.g. the five `brand*` fields to change the brand hue. Nothing else needs touching.
3. Run `flutter test test/design_system/tentura_color_palette_test.dart` (wrapped, see `AGENTS.md`): it fails if a pair drops below WCAG contrast (every text tier, `textFaint` included, ≥ 4.5:1 on `bg` and `surface`; `textMuted` and `textFaint` also on `surfaceSunken` and a hovered row; every `on*` on its container ≥ 4.5:1).

Rules: feature code never writes hex values; it reads `Theme.of(context).colorScheme.*` or `context.tt.*`. Don't add a colour anywhere but the palette — add a role to `TenturaColorPalette` (both modes) and map it.

## Type scale (semantic)

Primary font: **Inter** (bundled assets). Use `TenturaText.*` helpers and `ThemeData.textTheme` roles — **never** inline `fontSize:` in `features/**` or `ui/**` (enforced by `no_inline_font_size` where enabled).

| Role                          | TenturaText / TextTheme                                                | Size | Weight | Line height           |
| ----------------------------- | ---------------------------------------------------------------------- | ---- | ------ | --------------------- |
| Card / beacon title           | `titleMedium`                                                          | 18   | 700    | 1.22                  |
| Large title                   | `titleLarge`                                                           | 20   | 700    | 1.22                  |
| Section / small title         | `titleSmall`                                                           | 15   | 600    | 1.25                  |
| Body                          | `bodyMedium`                                                           | 15   | 400    | 1.40                  |
| Body large                    | `bodyLarge`                                                            | 16   | 400    | 1.40                  |
| Metadata / status / secondary | `bodySmall`                                                            | 13   | 500    | 1.35                  |
| Primary actions / buttons     | `labelLarge`                                                           | 15   | 700    | 1.20                  |
| Chips / secondary labels      | `labelMedium`                                                          | 13   | 600    | 1.20                  |
| Bottom nav labels             | `TenturaText.navLabel` (`NavigationBarTheme` in app theme)             | 12.5 | 600    | 1.20                  |
| Type / offer labels           | `TenturaText.typeLabel` (Inter; letter-spaced, not a second font)         | 13   | 700    | 1.35 (letterSpacing 0.3) |
| Tab labels                    | `TenturaText.tabLabel` (`TenturaUnderlineTabs`)                        | 13   | 600    | 1.20                  |
| Command emphasis              | `TenturaText.command`                                                  | 15   | 700    | 1.20                  |

`command`, `typeLabel`, `tabLabel`, and `navLabel` are **TenturaText** helpers only (not separate `TextTheme` slots). All other rows map to both `TenturaText.*` and `ThemeData.textTheme` via `TenturaTheme.baseTextTheme` in `tentura_theme.dart`.

For **tabular numerals** (timers, counts): `TenturaText.withTabular(style)`.

## Breakpoints & WindowClass

Width drives layout density, **not** font size:


| WindowClass | Width (logical px) | Behavior |
|-------------|-------------------|----------|
| `compact` | &lt; 600 | Phone; smallest density tokens |
| `regular` | 600 ≤ *w* &lt; 840 | Tablet / narrow desktop; medium tokens (same class at width 839.5, etc.) |
| `expanded` | ≥ 840 | Wide desktop; largest density tokens, `contentMaxWidth` cap |


`TenturaResponsiveScope` selects `TenturaTokens` preset per class. **TextTheme sizes stay identical** across classes; only padding, gaps, icon sizes, avatar sizes, button heights, app bar / bottom nav heights, and max content width change.

On **regular** and **expanded**, tab and standalone route bodies use [`TenturaContentColumn`](../packages/client/lib/design_system/tentura_responsive_scope.dart) to center content at `contentMaxWidth` **560** / **720** logical px respectively. **Compact** has no cap (`TenturaContentColumn` is a no-op). Room chat uses [`TenturaChatColumn`](../packages/client/lib/design_system/tentura_responsive_scope.dart): it stays full-panel below `chatWideWidth` **840** and centers list/composer content at `chatColumnMaxWidth` **720** once the chat panel is wide. [`TenturaResponsiveScope`](../packages/client/lib/design_system/tentura_responsive_scope.dart) at the app root applies token density only — it does **not** cap layout width globally (avoids clipping the nav rail or graph canvas).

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
| Forward recipient search | In place: the header turns into a search field that filters the recipient list (active tab only); back closes the search ([`forward_recipient_picker.dart`](../packages/client/lib/features/forward/ui/widget/forward_recipient_picker.dart), #453) | Same, in the content column; no overlay or detail pane (the old `forward_search_overlay.dart` is gone) |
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

## Hard floors

- **Metadata / secondary readable text:** minimum **13** logical px (`bodySmall`).
- **Body:** minimum **15** (`bodyMedium` / `body`).
- **Action labels:** minimum **15** (`labelLarge`).
- **Bottom nav labels:** **12.5** is the **only** allowed exception below 13.
- **Banned** in `packages/client/lib/features/**` and `packages/client/lib/ui/**`: literal font sizes **8, 10, 11, 12** (use semantic roles instead).

Do **not** scale the whole UI proportionally from screen width (no `fontSize: 14 * (width / 390)`).

**Compact width:** reflow actions (e.g. second row for tertiary) and use ellipsis on tabs — do **not** visually shrink tab or action text with `FittedBox` / proportional font hacks.

## Beacon detail — type hierarchy

On **Beacon view** (`features/beacon_view`), tabs are **Items**, **People**, **Log**. Keep a clear ladder:

| Element | Role |
|--------|------|
| App bar title ([`BeaconViewScreen`](../packages/client/lib/features/beacon_view/ui/screen/beacon_view_screen.dart)) | `titleLarge` (20 / 700) |
| Beacon title (header) | `titleMedium` (18 / 700) — pass `titleStyle` into [`BeaconCardHeaderRow`](../packages/client/lib/ui/widget/beacon_card_primitives.dart) from the detail screen only; **list cards** keep default `titleSmall`. |
| Operational header ([`BeaconOperationalHeaderCard`](../packages/client/lib/features/beacon_view/ui/widget/beacon_operational_header_card.dart)) — STATUS / NOW / YOU / ACT | STATUS & NOW: `TenturaText.status` (13); YOU segment: `bodySmall`; ACT buttons: `labelLarge` (15 / 700) |
| Items tab foldable section titles | `titleSmall` (15 / 600) |
| Items tab coordination **collapsed** summary (accent line under section title) | `TenturaText.status` (13 / 500) |
| Items tab coordination **expanded** diagnosis title | `TenturaText.typeLabel` (13 / 700) |
| Items tab prose (need excerpt, pinned facts, coordination copy) | `bodyMedium` (15 / 400) |
| Metadata (counts, timestamps) | `bodySmall` / `TenturaText.status` (13) |
| People tab display name | `titleSmall` — below beacon title, above body message |
| Log tab section headers | `titleSmall` — same weight as other section titles |
| Primary / secondary Material buttons (incl. [`CardTriageActionRow`](../packages/client/lib/ui/widget/card_triage_action_row.dart), beacon detail CTAs) | `labelLarge` (15 / 700) via `theme.textTheme.labelLarge` |

## Forward Beacon picker — type hierarchy

On **Forward Beacon** (`features/forward` — `ForwardBeaconPage`, `ForwardRecipientRow`, `ForwardScopeLinks`, `ForwardBottomComposer`), keep a compact list hierarchy; do not compete with `titleMedium` on every row.

| Element | Role |
|--------|------|
| Screen title (top bar) | `TenturaText.title` / `titleMedium` (18 / 700) — same as other modal-style titles |
| Subtitle (beacon title · lifecycle) | `bodySmall` muted |
| Context strip (author · context · dates) | `bodySmall` + `metadataAvatarSize` / token gaps from `context.tt` |
| Scope tabs (best / unseen / involved) | `TenturaText.tabLabel` (13) for label; `bodySmall` or tabular `bodySmall` for `/count`; **ellipsis** when tight — **no `FittedBox` scale-down** |
| Recipient display name | `titleSmall` (15 / 600), not `title` — use `SelfUserHighlight.nameStyle` with `TenturaText.titleSmall` as base |
| Presence + involvement line | `bodySmall` for presence; `TenturaStatusText` + `TenturaTone` for forward-path status (plain text, not chips) |
| Personalized note action (add/hide) | **Icon only** (`add_comment_outlined` / `expand_less`), **immediately left of** the row checkbox, with the same strings as **tooltip** when the row is selected |
| Per-recipient + shared note fields | Same tokenized `InputDecoration` (surface, border, `TenturaRadii.cardDense`, `TenturaText.body` for input) |
| Primary Forward CTA | `TenturaText.command` / `OutlinedButton` with height ≥ `context.tt.buttonHeight` |
| List row avatars + checkbox hit targets | Avatar size from `context.tt` (`avatarSize` = medium bucket); checkbox visual stays small but wrap in at least **44×44** logical px tap target |

## No global text scaler override

Do **not** wrap the app in `MediaQuery.copyWith(textScaler: TextScaler.noScaling)`. Let Flutter apply system / accessibility text scaling. Design dense cards so they remain usable at **text scale ~1.3** (wrap rows, allow soft wrap, reduce padding via tokens if needed — never shrink semantic type below floors).

## Principles

1. **Information first** — quiet surfaces; no ornamental gradients, heavy shadows, or badge clouds.
2. **Statuses = plain colored text** — semantic color on **`bodySmall`**-scale type (see [`TenturaText.status`](../packages/client/lib/design_system/tentura_text.dart)); no `Chip` / pill backgrounds for state on operational surfaces.
3. **Flat record cards** — white surface, 1px border, radius from tokens, padding/gap from `context.tt`, shadow minimal or off.
4. **Hairlines** — use [`TenturaHairlineDivider`](../packages/client/lib/design_system/components/tentura_hairline_divider.dart), not nested cards. **Exception:** My Desk live-obligation sub-cards may nest one outlined [`TenturaTechCardStatic`](../packages/client/lib/design_system/components/tentura_tech_card.dart) (`tt.bg` / `tt.borderSubtle`, optional `radius: TenturaRadii.cardDense`, padding `tt.cardGap`) inside a Request card — no second elevation.
5. **Tabs** — underline row with 2px active indicator ([`TenturaUnderlineTabs`](../packages/client/lib/design_system/components/tentura_underline_tabs.dart)), not `SegmentedButton` on beacon detail. Labels stay at **13px** logical size. Text-only tabs use **ellipsis** when width is tight. When optional **icons** are passed (request detail), labels hide together if icon+text does not fit each equal slot — badges are not part of that fit decision; icon-only tabs keep the label via Tooltip / Semantics. Vertical padding follows **`context.tt.rowGap`** (density), not a fixed px hack.
   - **`compactIconTabs`** — `Set<int>` of tab indices rendered at fixed width (`context.tt.tabCompactWidth`: **56** dp compact, **64** dp regular/expanded) with icon-only cells; badges overlay the icon. Request detail no longer uses it: Now, Chat and People are equal labeled slots (labels fall back to icon-only when they do not fit).
   - **Counts** — a *collection size* ("Unread 7", "Not yet seen 3") is a plain muted tabular number after the label (`TenturaTabCountStyle.plainText`); a filled `TenturaCountBadge` is reserved for *new / needs-attention* counts (e.g. unread chat). No parenthesised "(3)".
   - **Tab hit target** — every tab cell is wrapped in `ConstrainedBox(minHeight: kMinInteractiveDimension)` (**48** dp minimum interactive height), including icon-only compact cells.
6. **Button hierarchy** (themed once in `TenturaTheme`): **Filled** = the one primary action on a screen; **Filled.tonal** = secondary actions (brand container); **Text** = tertiary; **Outlined** = neutral frame (`outlineVariant`), brand ink. All share `tt.buttonRadius`, `tt.buttonHeight` and `labelLarge`. Disabled filled buttons are neutral grey, never a washed-out brand. Count badges are brand (`BadgeTheme`), not error red.
7. **Actions** — [`TenturaTextAction`](../packages/client/lib/design_system/components/tentura_text_action.dart) / [`TenturaCommandButton`](../packages/client/lib/design_system/components/tentura_command_button.dart); avoid filled buttons inside dense cards unless truly primary.
8. **Avatars** — unified [`TenturaAvatar`](../packages/client/lib/design_system/components/tentura_avatar.dart) with four buckets via `TenturaAvatarSize`: **big** (120, profile hero), **medium** (`avatarSize`, list rows / people tab), **small** (`metadataAvatarSize`, facepiles / coordination footer), **tiny** (`avatarTinySize`, inline log/timeline). The constructor takes `profile`, `sizeBucket`, and an optional `size` override. Use `showAuthorStar` for the author star, `isSelf` for the viewer halo, and `isOnline` for the presence dot. Set `meritDebugChrome` only on the rating screen to show MeritRank arcs and the eye or mutual-trust mark. Viewer identity is resolved only in [`SelfAwareAvatar`](../packages/client/lib/ui/widget/self_aware_profile_avatar.dart) (never in the DS widget). Facepiles use [`OverlappingPeopleAvatars`](../packages/client/lib/ui/widget/overlapping_people_avatars.dart) with `selfUserId` + `starredProfileId`. Photo-less avatars draw initials on a per-person hue (`TenturaColorPalette.avatarHueFor(userId)`), so a list of people is scannable by colour.
9. **A11y** — min tap targets (e.g. button height from tokens); respect system text scaling.

### Badge slots

| Slot | Avatars | Field nodes | Graph nodes |
|---|---|---|---|
| top-start | — | Object state (blocked, unavailable, deleted account, or Request status) if present, else trust disc | — |
| top-end | Author star | Unread attention dot | Forwarded on |
| bottom-end | Presence dot | Forward-tree outcome marks | — |
| bottom-start | — | +N count | +N count (anonymous-forwarder count wins over hidden-neighbour count) |
| bottom-centre | — | — | Recipient marker label |

All overlays use `PositionedDirectional` or start/end geometry. Never anchor them with `left` or `right`. Use one badge per slot. Object state takes precedence over the trust disc.

### Updates feed (home tab)

Dense list rows, not cards. Scaffold uses `tt.bg`. Row padding is `tt.listRowPadding`. Headline is the Request title (`titleSmall`); event copy is line 2 (`bodySmall`); relative time sits on line 1 (`bodySmall` + tabular, `textFaint`). Unread leading glyph is `tt.surface` with a `tt.info` dot (`unreadDotSize`); separators are `TenturaHairlineDivider`. Search uses `searchBarHeight` / `searchBarRadius`. Tab counts on this screen use `TenturaTabCountStyle.plainText`. Top bar stays `TenturaTopBarTone.surface` so the `--info` “Read all” action keeps contrast.

## Token summary (light)


| Token                                                              | Role               |
| ------------------------------------------------------------------ | ------------------ |
| `bg`                                                               | `#F8FAFC` scaffold |
| `surface`                                                          | `#FFFFFF` cards    |
| `border` / `borderSubtle`                                          | hairlines          |
| `text` / `textMuted` / `textFaint`                                 | hierarchy          |
| `info` (sky) / `good` (emerald) / `warn` (amber) / `danger` (rose) | semantics          |
| `listRowPadding` / `searchBarHeight` / `searchBarRadius` / `unreadDotSize` | dense Updates list |


## Components by role (look here before writing a widget)

Find the role you need, then use or extend the listed widget: a parameter, a slot or a named constructor. Write a new class only when nothing here fits. A thin feature widget that composes one of these and adds behaviour (not a second look) is fine. Paths: `lib/design_system/components/` (DS) and `lib/ui/widget/` (ui).

| Role | Use | Notes |
|---|---|---|
| Screen top bar | `TenturaTopBar` (DS); `TenturaTopBarControl` for actions; `AutoLeadingWithFallback` (ui) for Back | Raw `AppBar` is linted (`use_tentura_top_bar`) |
| Title with filter / trailing control | `TenturaTitleFilterControls` (DS) | Collapses trailing control first |
| Tabs | `TenturaPrimaryTabBar` (top level), `TenturaUnderlineTabs` (in content) (DS) | |
| Card / grouped surface | `TenturaTechCard`, `TenturaTechCardStatic` (DS) | |
| Request card in a list | `BeaconCardShell` + `BeaconCardHeaderRow` / `BeaconRequestPreviewIdentity` (ui) | |
| Navigation rows on one surface | `TenturaMenuGroup` + `TenturaMenuTile` (DS) | Settings, profile menus |
| Section header (+ count, helper) | `TenturaSectionHeader` (DS) | |
| Count badge | `TenturaCountBadge` (DS) | |
| Status line / lifecycle | `TenturaStatusText`, `TenturaStatusLine` (DS); `BeaconCardPill` (ui) | `BeaconCardPill` is retiring (Profile redesign); `TenturaRelationChip` is unused and becomes `TenturaToneChip` |
| Muted meta line / type label | `TenturaMetaText`, `TenturaTypeLabel` (DS) | |
| Icon + text item, icon-lead info rows | `BeaconCardMetaItem` (ui); `BeaconHudIconRow`, `BeaconHudMetadataTable`, `HudLabeledMultiline` (ui) | |
| "Open the full list" summary row | `TenturaAttentionSummaryRow` (DS) | |
| Empty / caught-up / error / first load | `TenturaEmptyState` (DS); `CaughtUpPanel`, `ScreenLoadErrorPanel`, `TenturaFirstLoadGate`, `FirstLoadStatusPanel` (ui) | |
| Progress | `TenturaCircularProgress` (DS); `TenturaTopBar.loadingBar`, `LinearPiActive` (ui) | Raw `CircularProgressIndicator` is linted |
| Divider | `TenturaHairlineDivider`, `TenturaVerticalHairline` (DS) | |
| Avatar | `TenturaAvatar` (DS); `SelfAwareAvatar`, `PresenceAvatar` (ui); `PrivatePersonAvatar` (phantoms) | Profiles go through `SelfAwareAvatar`; people without an account use `PrivatePersonAvatar` |
| Face pile | `TenturaAvatarStack` (DS, no +N); `OverlappingPeopleAvatars` (ui, +N); `BeaconInvolvedPeopleFacePile` (ui, author + helpers) | |
| Request identity tile | `BeaconIdentityTile` (ui) on `TenturaIdentityTileFrame` (DS) | |
| Images | `BeaconImage`, `BeaconImageGallery`; full screen `BeaconGalleryViewer`, `TenturaFullscreenImageViewer` (ui) | Never `Image.network` / `ClipRRect` in features |
| Person tags / capabilities | `PersonTagChip`, `AutoTagChip`, `TagGlyph`, `TenturaCapabilityGlyph` (DS); `BeaconRequirementsBar` (ui) | |
| Buttons and actions | `TenturaTextAction`, `TenturaCommandButton` (DS); `CardTriageActionRow`, `TenturaInfoHintButton`, `OneNodeButton` (ui) | Inline text actions in rows and cards use `TenturaTextAction` (it aligns with body text); dialogs and sheet footers use the themed `TextButton` / `TenturaSheetActions` |
| Bottom sheet / side sheet | `showTenturaAdaptiveSheet` + `TenturaSheetActions` footer, `TenturaSheetDismissGuard`, `TenturaSheetSnackBarHost`, `UnfocusSheetBody` | Not `showModalBottomSheet` |
| Confirmation | `TenturaConfirmDialog.show` (DS) | Not a hand-built `AlertDialog` |
| Popup / overflow menu | `showAnchoredPopupMenu` (ui) | |
| Layouts | `TenturaContentColumn` (DS scope), `TenturaListDetailLayout`, `TenturaSupportingPaneLayout` (DS); `AccordionExpansionGroup` / `AccordionExpansionTile` (ui) | |
| Chat surface | `BasicChatBody`, `BeaconRoomComposer` (ui) | Request Discussion and Post Replies share them |
| Relative time, show more, highlight | `RelativeTimestampTicker`, `ShowMoreText`, `FocusFlashHighlight` (ui); `TenturaChangeHighlight` (DS) | |
| Trust toggle / explanation | `TrustToggleLine`, `showTrustInfoSheet` (ui) | |
| Horizontally scrolled row | `TenturaEdgeFadedRow` (DS) | |

When a theme or consolidation change adds, renames or retires a component, update this table in the same change.

### Judge: reuse review

For the Alloy judge, on beads whose diff touches client UI. The project memory `0-judge-reuse-review` points here.

1. **What to check.** List every Widget class the diff adds, public or private `_X`. Also list every hand-built block that plays a role from the table above: a row, a header with a count, an empty state, a dialog, a sheet header or actions, a badge, an avatar or face pile, a notice, an inline text action.
2. **Where to look.** For each item, find its role in the table. Then grep `packages/client/lib` for existing classes with the same role suffix: in `design_system/`, in `ui/widget/` and in the same feature.
3. **When to retry.** If an existing widget fits, or would fit with one added parameter, slot or named constructor, the bead is not done. Answer retry and name the widget to use or extend, and the file to delete or fold. Treat code the same way when it copies something already in the repo, or repeats itself inside the diff: a second helper doing the same job, a block pasted twice.
4. **What is allowed.** A new class is fine when nothing fits and it is built from design-system primitives. A class that only composes a design-system component and adds behaviour is also fine.
5. **Limit.** Retry only when you can name the existing code. Taste, naming and layout preferences are not grounds for retry.

## Top app bar

Use [`TenturaTopBar`](../packages/client/lib/design_system/components/tentura_top_bar.dart) for every normal feature/shared UI top bar. It owns the Material 3 app-bar chrome, token-driven height (`tt.appBarHeight`: 56 compact, 60 regular/expanded), title spacing, surface tint, progress strip, and content-column alignment. Raw `AppBar` / `SliverAppBar` are reserved for immersive overlays that intentionally draw over camera, map, or media content.

Tone policy:

- Every top bar paints on the **surface** colour (`colorScheme.surface`) with `onSurface` ink; brand colour is reserved for actions and selection (UI review #195).
- `TenturaTopBarTone.primary`: marks the home-tab roots (MyWork, Inbox, Friends, Profile). Same colours as `surface`; it records intent. `TenturaPrimaryTabBar` draws brand-coloured selection on that surface.
- `TenturaTopBarTone.surface`: pushed/standalone screens and dialogs.
- Pushed screens use `AutoLeadingWithFallback(fallbackPath: …)` so a deep-linked / refreshed page still has a back button.
- Immersive exceptions: QR scanner, map picker, gallery/image viewers, room attachment gallery.

Alignment policy:

- `TenturaTopBarAlignment.content` is the default. Bar background spans the pane; the internal `[leading] [title] [actions]` row aligns to the same horizontal geometry as body content (`screenHPadding` + `TenturaContentColumn`).
- `TenturaTopBarAlignment.fullWidth` is for full-bleed canvases such as graph and rating scatter screens.
- Multi-pane screens use the `row:` escape hatch and the same pane-width helper as the body (Inbox expanded, BeaconView split).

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
| Plain text status                                | `Chip` / `SegmentedButton` in `beacon_view` `widget/` + `screen/`                                                          |
| `context.tt` gaps/padding (`rowGap`, `cardGap`, `tightGap`, …) + `tt.cardRadius` / `TenturaRadii.*` | `EdgeInsets.only(top: 6)` / `BorderRadius.circular(12)` and other raw-number insets/radii in **all** `features/**` and `ui/**` |


Custom lint: `no_operational_raw_color`, `no_operational_raw_text_style`, `no_operational_pill_widgets_in_beacon_view` in [`packages/tentura_lints`](../packages/tentura_lints); plus `no_inline_font_size`, `no_raw_edge_insets`, `no_raw_border_radius`, and `use_tentura_top_bar` for `features/**` and `ui/**` (design-system files, tests, and immersive overlay allowlist are exempt). If a spacing/radius token is missing, add it to `tentura_spacing.dart` + `tentura_tokens.dart` (or `tentura_radii.dart`) first — e.g. `tightGap` (2px hairline nudge between stacked metadata lines). The `material-3-flutter` agent skill summarizes this workflow.

## Web viewport

`packages/client/web/index.html` must use `width=device-width, initial-scale=1.0`, `viewport-fit=cover`. Do **not** set `maximum-scale=1` or `user-scalable=no` (hurts accessibility and zoom).

**PWA:** `manifest.json` sets `"display": "standalone"` and `"orientation": "portrait-primary"` for installed mobile apps. See [Orientation policy](#orientation-policy) above.

If the design doc and code disagree, update the doc after confirming product intent.
