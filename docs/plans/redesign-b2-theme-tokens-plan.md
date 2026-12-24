# Redesign B2 — porting the visual language into the Tentura theme and tokens

Status: **draft rev 2** (2026-12-05; rev 2 applies the Astra review — see §13) · Epic: #1387 (redesign) · Owner-approved direction: **B2**

## 0. Summary

The owner approved mockup direction **B2**: Material 3 Expressive mood, a sky-blue primary, a warm terracotta/coral accent reserved for "awaiting your decision", Roboto Flex with expressive page titles, calm A-sized controls (32 px chips, 40 px buttons, 48 px tabs), borderless white cards on a tinted background, and clear tonal steps in both themes. Two independent review rounds informed it (Astra/GPT-6 colourist round, Gemini 4 Neon round).

This plan moves that language into the **design system only**: palette, ColorScheme mapping, typography, shape, spacing, sizes, component themes and shared components. Every screen then inherits it through `context.tt`, `TenturaText` and `ThemeData`. Per-screen layout redesigns are separate epics that follow this one (§11).

Sources of truth for values:

- Mockup canvas: https://claude.ai/artifact/JCmPGFRdRNUggDSmneJNqq, pages **B2** and **B2x**.
- Mockup sources: `docs/design/redesign-mockups/` (BRIEF.md, BRIEF2.md, `project/b2-*.dc.html`, `project/b2x-*.dc.html`).
- Final token values: §2 of this document. The generator that produced the mockups is scratch-only; this table supersedes it.

## 1. Goals and non-goals

**Goals**

1. Every colour in §2 exists as a palette role in `TenturaColorPalette.light` / `.dark` and is reachable through `ColorScheme` or `context.tt`. No hex in feature code (existing lint invariant holds).
2. Typography switches from Inter to Roboto Flex on a single M3 type scale (§3).
3. Shape, spacing and size tokens match §4, per window class.
4. `TenturaTheme` component themes (buttons, chips, badges, navigation bar and rail, tabs, cards, inputs, sheets, dialogs, switches, list tiles, top bar) produce the B2 look by default, so most screens change with zero feature edits (§5).
5. Shared components carry the B2 rules: borderless tonal cards, circular avatars, avatar stacks, two counter styles, photo treatment, attention vs neutral semantics (§6).
6. Design-system docs, `.cursor/rules/tentura-design-system.mdc`, the `material-3-flutter` skill and the custom lints describe the new rules (§7).
7. Contrast and theme tests guard every new pair (§8).

**Non-goals**

- Screen layout changes: Requests list sections and "Needs you" card, Request two-pane rework, Posts feed, People/Profile, Activity, desktop shell with rounded panes beyond the token level. Those are per-screen epics (§11).
- Copy, behaviour, data, routing.
- The Field (graph) canvas colours (`tentura_field_backdrop_colors.dart`) and capability/tag tints, except the harmonisation check in U1.
- Golden tests: forbidden project-wide; use structural widget tests.

## 2. Colour tokens (final values)

### 2.1 Surfaces and lines

| Token (new name) | Light | Dark | Use |
|---|---|---|---|
| `bg` (ColorScheme `surface`) | `#EFF3F8` | `#0E1216` | scaffold, mobile page background, desktop pane background |
| `card` (`surfaceContainerLowest`) | `#FFFFFF` | `#1F262D` | cards, list sections, sheets, dialogs, desktop Discussion pane |
| `inset` (`surfaceContainerHigh`) | `#E3E9F0` | `#27313A` | quotes, composer, search field, counters (neutral), tags, filter chip unselected fill when filled, tracks |
| `insetStrong` (`surfaceContainerHighest`) | `#D3DCE5` | `#394650` | pressed/hover of inset, progress tracks |
| `frame` (desktop shell + rail) | `#DDE4EC` | `#161C22` | area behind rounded desktop panes and the navigation rail |
| `navSurface` | `#FFFFFF` | `#182129` | bottom navigation bar |
| `navDivider` | `#D3DCE5` | `#394650` | 1 px top divider of the bottom navigation bar (replaces shadow) |
| `paneBorder` | `#D5DEE8` | `#303B45` | 1 px border of a white pane sitting on `bg` (desktop Discussion) |
| `divider` (in-card) | `#E3E9F0` | `#303B45` | hairlines between rows inside a card |
| `chipInCard` | `#E3E9F0` | `#313D48` (+1 px `#3E4C59` border) | pills/chips placed inside a card in dark |
| `photoHairline` | `rgba(0,0,0,0.06)` | `rgba(255,255,255,0.08)` | 1 px inset stroke on every photo |
| `scrim` | `#000000` | `#000000` | unchanged |

Dark desktop: panes use `bg`, the Discussion pane uses `card`, the shell behind them is `frame` `#161C22`; because dark luminance ratios are small (frame↔bg 1.10, frame↔card 1.12, card↔inset 1.16), every dark pane on `frame` also gets the 1 px `paneBorder`. Acceptance for dark separation is pair-specific thresholds in the test (§8) **plus** visual sign-off in U12.

Rule (owner, twice): **every layer needs a visible tonal step in both themes** — bg → card → inset, bg → nav bar, frame → pane. Stock M3 container tones are too close; do not regress to them.

### 2.2 Text and icons

| Token | Light | Dark | Use |
|---|---|---|---|
| `text` (`onSurface`) | `#181C20` | `#E0E2E8` | primary text |
| `textMuted` (`onSurfaceVariant`) | `#465563` | `#BBC7D2` | metadata, secondary text, captions |
| `textFaint` | `#586673` (verify ≥4.5:1 on `bg`, `card`, `inset`) | `#A7B4C0` (verify) | tertiary text (timestamps) |
| `icon` | `#46515B` | `#C0CBD4` | neutral icons (nav, top bar, row icons); primary only on actions |
| `outline` | `#71787E` | `#8B9198` | outlined buttons/controls frame |
| `outlineVariant` | `#C1C7CE` | `#41474D` | decorative outlines |
| `addTagOutline` | `#7A848E` (3.11:1 on `inset`) | `#8A949E` | "+ Add tag" solid outline (non-text ≥ 3:1 on its background) |

### 2.3 Primary (brand, sky blue)

| Token | Light | Dark |
|---|---|---|
| `brand` (`primary`) | `#006493` | `#8DCDFF` |
| `onBrand` | `#FFFFFF` | `#00344F` |
| `brandContainer` (`primaryContainer`) | `#C9E6FF` | `#004B70` |
| `onBrandContainer` | `#001E30` | `#C9E6FF` |
| `selection` (`secondaryContainer`: tonal buttons, selected chips, nav indicator, selected list row) | `#D2E5F5` | `#304B5D` |
| `onSelection` (`onSecondaryContainer`) | `#0C1D29` | `#D3E5F6` |
| outgoing chat bubble | `#C9E6FF` | `#004B70` |

### 2.4 Attention (tertiary, terracotta/coral) — "awaiting your decision" only

| Token | Light | Dark | Use |
|---|---|---|---|
| `attention` (`tertiary`) | `#A8361C` (5.08:1 on `attentionContainer`; mockup `#B83B1F` failed at 4.43) | `#FFB4A0` | filled CTA inside attention containers (Review offer, Accept), attention text ("1 offer to review", "waiting for your answer"), attention dot, nav badges |
| `onAttention` (`onTertiary`) | `#FFFFFF` | `#4D1609` | |
| `attentionContainer` (`tertiaryContainer`) | `#FFDBD1` | `#5A2A20` | "Needs you" card, "Offer to review" panel |
| `onAttentionContainer` | `#3A0B01` | `#FFDBD1` | |
| `attentionInset` | `#FFF1EC` | `#3D1D17` | quote/preview box inside an attention container |
| `attentionInsetBorder` | transparent | `#7E3F31` | 1 px border of that box (dark only) |
| `attentionCounter` / `onAttentionCounter` | `#FFDAD1` / `#7C2410` | `#5A2A20` / `#FFDBD1` | 20 px counter pill for decision counts |

Semantic rule: tertiary/coral marks **only items awaiting the viewer's decision** (offer to review, Needs-you section, People tab badge on own Request with pending offers, decision-pending Activity row, nav badge for such counts). Everything else (new people, invitations, replies, unread messages, drafts, lifetimes) uses neutral counters; a post lifetime < 24 h uses `warn` (a deadline, not a decision). **Default is neutral; attention is an explicit opt-in** at the call site.

Text-on-container rule: inside attention containers body text uses `onAttentionContainer`; `attention`-coloured text and `textFaint` are allowed only on `bg`, `card`, `attentionInset`. Likewise `warn` text only on `bg`/`card` (amber on `inset` is 4.11:1) — inside insets use `onWarnContainer` on `warnContainer`.

### 2.5 Status families (kept, re-valued)

| Token | Light | Dark | Use |
|---|---|---|---|
| `good` / `goodContainer` / `onGoodContainer` | `#047857` / `#B7F1C4` / `#00210C` | `#7DDB9E` / `#00522A` / `#B7F1C4` | positive outcome only (completed, enough help). **No longer `tertiary`** — custom token only |
| `warn` / `warnContainer` / `onWarnContainer` | keep current amber family; re-verify contrast on new `bg`/`card` | same | risk/deadline warnings (not decisions) |
| `danger` (`error`) / `onDanger` / containers | `#BA1A1A` / `#FFFFFF` / `#FFDAD6` / `#410002` | `#FFB4AB` / `#690005` / `#93000A` / `#FFDAD6` | errors and destructive actions **only** — never badges |
| `neutralCounter` / `onNeutralCounter` | `#E3E9F0` / `#40484F` | `#29333C` / `#C4CFD9` | 20 px counter pill for collection sizes |
| `finishedTile` / `onFinishedTile` | `#E3E9F0` / `#52606D` | `#313D48` / `#C0CBD4` | category tile of finished/archived items (no mint green) |

### 2.6 Avatar initials swatches (fixed set, M3 containers)

Initials avatars draw on one of a small fixed set; `avatarHueFor(userId)` keeps choosing deterministically.

| Swatch | Light container / on | Dark container / on |
|---|---|---|
| blue | `#D5E3FF` / `#001B3C` | `#284777` / `#D5E3FF` |
| sky | `#C4E7FF` / `#001E2E` | `#264458` / `#C4E7FF` |
| indigo | `#E1E0FF` / `#16134A` | `#3E3D74` / `#E1E0FF` |
| mauve | `#F7DCFF` / `#2E1A36` | `#46324E` / `#F2D9F9` |
| teal | `#CDE8E1` / `#05201C` | `#1F4A43` / `#B6EFE4` |
| brand | `#C9E6FF` / `#001E30` | `#004B70` / `#C9E6FF` |

No amber/olive/green swatches (they read muddy in dark and clash with attention/good).

### 2.7 Old → new mapping contract (U1 must cover every row)

| Existing role | Fate |
|---|---|
| `brand`, `onBrand`, `brandContainer`, `onBrandContainer` | kept, re-valued (§2.3) |
| `brandBorder`, `skyBorder` (tokens) | kept as alias of `outline`-family focus/selected border; re-valued to `brand` at 40 % alpha over `card` — audit consumers |
| `bg` | kept = ColorScheme `surface` (re-valued) |
| `surface` | renamed in meaning to `card` (`surfaceContainerLowest`); keep the `surface` getter as a deprecated alias of `card` until U12, then remove |
| `surfaceSunken` / `surfaceSunkenStrong` | → `inset` / `insetStrong` (aliases until U12) |
| `border` / `borderSubtle` / `borderStrong` | `divider` / `divider` / `outline`; today `toColorScheme` maps `outline = border` (light hairline) and `outlineVariant = borderStrong` — **reversed vs M3**. U1 flips to M3 semantics (`outline` = strong control frame, `outlineVariant` = decorative) and migrates every `colorScheme.outline*` consumer in the same unit (grep list attached to the bead) |
| `text`, `textMuted`, `textFaint` | kept, re-valued |
| `info` (tokens) | → `brand` |
| `good*`, `warn*`, `danger*` | kept, re-valued; `goodContainer`/`onGoodContainer` get `tt` getters **before** tertiary stops being `good` |
| `attentionHighlight` (tokens) | → `attentionContainer` |
| graph/field colour tokens | unchanged values in this epic; re-checked against new `bg`/`card` in U1 (contrast of labels/rings), changes filed to the Field style-only plan |
| fixed / inverse ColorScheme roles | `inverseSurface` `#2D3135` / `#E0E2E8`, `onInverseSurface` `#EEF1F6` / `#2D3135`, `inversePrimary` `#8DCDFF` / `#006493`; `primaryFixed*` = brandContainer family |
| `copyWith` / `lerp` / semantic tone resolution (`TenturaTone`) | every new role added to both; tone enum gains `attention` and `neutral` |

`tertiary` consumers are **not** three call sites: an exhaustive grep (`tertiary` in `lib/`, 19 hits in 14 feature files incl. graph node, constellation edge style/ring layer/minimap/body, profile shared beacons, room message tile, inbox watchlist row, coordination UI, unified forward row, card triage row, chat body) must be attached to U1, and each consumer migrated **by meaning** (positive outcome → `tt.good`; decision → attention; decorative graph colour → explicit Field token) **before** the remap. The Field backdrop derives from the scheme — U1 includes a Field visual regression check.

## 3. Typography

### 3.1 Font

- Family **Roboto Flex** (OFL 1.1), bundled as an asset, replacing Inter in `pubspec.yaml` `fonts:` and `TenturaText._kFontFamily`. Add `OFL.txt` next to the font.
- Width axis pinned to **100** (no wide headlines; reviewers flagged synthetic width).
- Weights used: 400, 500, 600, 650, 700 (650 only via the variable font).
- The client is web-only (WASM/skwasm). Variable-font weight rendering must be verified there (U0 spike). Fallback if `FontWeight` does not drive the `wght` axis reliably: commit **static instances** generated offline once with fontTools `varLib.instancer` (`wght` 400/500/600/700, `wdth` 100, `opsz` pinned per instance: 14 for 400/500, 20 for 600, 36 for 700) and declare them per weight in `pubspec.yaml`, exactly like Inter today. The Flutter manifest only accepts weights in steps of 100, so in the static fallback every 650 becomes **600** (documented substitution; no separate family). Verify that punctuation, `«»`, `—`, `№`, tabular figures and Cyrillic survive subsetting.
- Subset to Latin + Latin-1 + Latin Extended-A + Cyrillic (RU UI) with `pyftsubset` offline; target total font payload ≤ current Inter payload + 30 %. Record the before/after bytes in the U0 note.
- Tabular figures: keep `TenturaText.withTabular` (`FontFeature.tabularFigures()`), required for all counters/timers.

### 3.2 Type scale

Sizes identical across window classes except page/detail titles (desktop step). Line heights are absolute logical px — convert to Flutter `height = lineHeight / fontSize`.

**Slot semantics stay as the code uses them today** to avoid a mass migration: `bodyMedium` = body (today's body slot), `bodySmall` = metadata (today `TenturaMetaText` reads `bodySmall`). This deviates from M3's numeric defaults on purpose. All 15 slots are specified below; the window-class step for titles is applied in `TenturaText.pageTitle(context)` / `detailTitle(context)` (read `TenturaResponsiveScope`), and `TenturaTheme` builds the `TextTheme` per window class so `Theme.of(context).textTheme` agrees.

| Role (TextTheme / TenturaText) | Size / line | Weight | Use |
|---|---|---|---|
| `displayLarge` / `displayMedium` | 57/64, 45/52 | 400 | unused by product UI; keep M3 values |
| `displaySmall` → `TenturaText.pageTitle` | 36 / 40 compact; 44 / 48 regular+expanded | 700 | home-root page titles ("Requests", "Posts", "Activity", "People") |
| `headlineLarge` / `headlineMedium` | 32/40, 28/36 | 650 | sheets' hero titles, onboarding |
| `headlineSmall` → `TenturaText.detailTitle` | 28 / 34 compact; 36 / 42 regular+expanded | 650 | Request / Post / Profile titles |
| `titleLarge` → `TenturaText.sectionTitle` | 20 / 26 | 650 | section headers ("Needs you", "In progress", "Today", "Trusted") |
| `titleMedium` → `TenturaText.cardTitle` | 18 / 24 | 600 | card titles, request titles in lists |
| `titleSmall` | 16 / 22 | 600 | row titles (people rows, compact rows), dialog titles in dense contexts |
| `bodyLarge` | 18 / 26 | 400 | lead paragraph (Request About on desktop) |
| `bodyMedium` / `TenturaText.body` | 16 / 24 | 400 | body, chat, About, quotes |
| `bodySmall` / `TenturaText.meta` / `TenturaMetaText` | 14 / 20 | 400 | metadata, supporting text, secondary lines |
| `labelLarge` / `TenturaText.command` | 14 / 20 | 600 | buttons, chips, tabs |
| `labelMedium` | 12 / 16 | 600 | counter pills, tags, nav labels |
| `labelSmall` → `TenturaText.eyebrow` | 12 / 16 | 650, letterSpacing +0.5, uppercase | eyebrows ("LOOKING FOR HELPERS · 1 OFFER", "OFFER TO REVIEW") |

Updates to the "Hard floors" section of `docs/tentura-design-system.md`:

- Metadata minimum becomes **14** (`bodyMedium`), body **16**, action labels **14**.
- **12** is allowed only through `labelMedium` / `labelSmall` (counters, tags, nav labels, eyebrows). Literal `fontSize: 12` stays banned in `features/**` and `ui/**` (lint unchanged); 12 exists only inside `TenturaText` / theme.
- The 12.5 nav-label exception is removed (nav labels are `labelMedium` 12/16).
- `TenturaText.typeLabel` and `navLabel` stay as **deprecated aliases** (forwarding to `eyebrow` / `labelMedium`) until U12, so units land independently; U12 removes them after the last caller migrates. `status` maps to `bodySmall` with tone colour.

## 4. Shape, spacing, sizes

### 4.1 Radii (`tentura_radii.dart`)

| Token | Value | Use |
|---|---|---|
| `card` | 24 | cards, list sections, attention containers |
| `pane` | 28 | desktop rounded panes, bottom sheets (top corners), dialogs |
| `inset` | 16 | quotes, inset previews; composer field = full |
| `thumbnail` | 12 | 64 px list thumbnails, photo collages (outer), desktop recent-item images (top corners) |
| `photoInner` | 4 | inner corners of multi-photo collages |
| `filterChip` | 8 | filter chips |
| `tag` | 8 | private person tags (24 px) |
| `categoryTile` | shape | expressive category tile (scalloped "cookie" shape, see §6.6) |
| `pill` / `button` | 999 | buttons, status pills, counters, search field, nav indicator |
| `avatar` | 999 | all avatars (circles) |
| `accentBar` | 4 | unchanged |

Remove `cardDense` (8) after migration or alias it to `inset` for nested cards; decide in U3 from usages.

### 4.2 Spacing (`tentura_spacing.dart`, per window class where noted)

| Token | Value | Notes |
|---|---|---|
| `screenH` (page gutter) | 16 compact; 24 regular; 32 expanded (content column) | titles and section headers align to the gutter |
| `cardPadding` | 16 | |
| `cardGap` (between cards) | 12 | |
| `sectionGap` | 24 | between sections |
| `headingGap` | 12 | section header → first card |
| `rowGap` | 12 | between rows of meta inside a card |
| `iconTextGap` | 8 | icon → label everywhere |
| `metaItemGap` | 12 | between icon+text meta items in one line (no "·" separator between iconed items) |
| `avatarTextGap` | 12 | |
| `photoGap` | 4 | gutters in photo collages |
| `topBarToTitle` | 4 | gap between the action row and the big page title on root screens |

### 4.3 Sizes (`tentura_tokens.dart`)

All values are **logical px**. Pills/counters/chips/tags specify a **minimum visual size**; content scales with text scale (a 12/16 counter at 2× needs 32 px), so components use `BoxConstraints(minHeight:, minWidth:)`, never fixed heights. Every interactive element (chips, tags with actions, setup chip, counters that open something) keeps a **≥ 48 px hit target** via padding or `MaterialTapTargetSize.padded` even when the visual is 24–32 px.

| Token | Value |
|---|---|
| `buttonHeight` | 40 (all classes); hit area ≥ 48 via `materialTapTargetSize.padded` / `MinInteractive` |
| `buttonHPadding` | 24 (16 for compact in-row buttons: `buttonHPaddingCompact`) |
| `filterChipHeight` | 32 |
| `tagHeight` | 24 |
| `statusPillHeight` | 24 |
| `counterPillHeight` / min width | 20 / 20, 6 px horizontal padding |
| `tabHeight` | 48 |
| `tabIndicator` | 3 px, rounded top corners, width = label width |
| `bottomNavHeight` | 80; indicator 56 × 32 |
| `railWidth` | 88 (labels below icons) with a 56 px FAB slot on top |
| `appBarHeight` (action row) | 56 compact; 64 regular+expanded |
| `avatarSize` (rows) | 40 |
| `activityActorAvatarSize` | 32 |
| `metadataAvatarSize` (stacks) | 24 (20 inside dense meta rows), ring 2 px `card` colour, overlap 6 px, later avatar on top |
| `avatarBigSize` (profile hero) | 104 compact; 120 regular+expanded |
| `thumbnailSize` | 64 |
| `categoryTileSize` | 44 (48 in "Needs you" header) |
| `iconSize` | 24 nav/top bar; 20 in controls; 18 inline meta |
| `listRowHeight` | 72 (people rows), 56 (setting rows) |
| `contentMaxWidth` | 720 regular; expanded list screens decide composition per screen epic. A split (main + side column) is admitted from the **available pane width** (main 720 + gutter 24 + side 320 + page gutters 2×32 = 1128), not from `expanded ≥ 840` alone |
| `discussionPaneWidth` | 400 (desktop Request) |
| `listPaneWidth` | 360 (People list on desktop) |

## 5. Component themes (`tentura_theme.dart`)

| Theme | B2 spec |
|---|---|
| `FilledButtonTheme` | height 40, full radius, `labelLarge` 14/20 600, padding 24 (16 compact), icon 20, icon gap 8; bg `primary`, fg `onPrimary`; disabled neutral grey (unchanged rule) |
| Filled tonal | bg `secondaryContainer` (`selection`), fg `onSecondaryContainer` |
| `OutlinedButtonTheme` | 1 px `outline`, fg `primary` (or `onSurface` for neutral like Decline) |
| `TextButtonTheme` | fg `primary`, same height/padding |
| Attention filled (inside attention containers) | `FilledButton.styleFrom(bg: tertiary, fg: onTertiary)` exposed as `TenturaButtonStyles.attention(context)` — not a theme default |
| `ChipTheme` / filter chips | height 32, radius 8, `labelLarge` 14; unselected: transparent fill + 1 px `outline`; selected: `secondaryContainer` fill, no border, leading check 18 px |
| `BadgeTheme` | small dot 8 px, large badge 18 px min, `labelMedium` 12 semibold tabular; default colour `neutralCounter` / `onNeutralCounter` (neutral is the default); decision counts (Requests nav badge = items needing you, People tab on own Request with pending offers) opt in to `tertiary` / `onTertiary` via `TenturaBadgeStyles.attention` |
| `HomeBottomNavigationBar` (custom, `features/home/ui/widget/home_bottom_navigation_bar.dart`) | its hard-coded 64 px indicator → 56×32 token, divider `tokens.border` → `navDivider`, bg → `navSurface`; the theme alone does not reach it |
| `NavigationBarTheme` | bg `navSurface`, 1 px top divider `navDivider` (no elevation/shadow, `surfaceTint` transparent), height 80, indicator 56×32 `secondaryContainer`, selected icon **filled** variant + `onSecondaryContainer`, unselected `icon`, labels `labelMedium` 12/16 (selected 600 + `onSurface`) |
| `NavigationRailTheme` (+ the expanded home **extended rail** and the pushed-route rail path — both must change) | bg `frame`, width 88 (extended: 220), same indicator/icon rules, `leading:` 56 px FAB "New request" (`primaryContainer` / `onPrimaryContainer`, radius 16) |
| `TabBarTheme` + `TenturaUnderlineTabs` | height 48, `labelLarge` 14/20 (selected 600 `primary`, unselected 500 `onSurfaceVariant`), indicator 3 px `primary` rounded, width = label; divider 1 px `divider` |
| `CardTheme` / `TenturaTechCard` / `TenturaTechCardStatic` | colour `card`, elevation 0, **no border**, radius 24, padding 16 — `TenturaTechCardStatic` paints its own border and must be changed directly |
| `TenturaCommandButton` | overrides padding, border, icon size and gap locally — align to the button tokens (40 px, 24/16 padding, icon 20, gap 8) |
| `InputDecorationTheme` | filled `inset`, no border, focus 2 px `primary`; search field full radius, height 48 |
| `BottomSheetTheme` / `DialogTheme` | colour `card`, radius 28 top / 28, drag handle 32×4 `outlineVariant` |
| `ListTileTheme` | min height 56/72, `titleSmall` 16/22 600, subtitle `bodyMedium` `onSurfaceVariant`, icon colour `icon`; keep `VisualDensity.standard` pin (pitfall in memory) |
| `SwitchTheme` | M3 switch with check icon on selected thumb; track `primary`; unselected track `insetStrong` + `outline` border (keep existing override that avoids `outline` hairline issue) |
| `DividerTheme` | 1 px `divider`, no indent by default |
| `SnackBarTheme`, `TooltipTheme`, `PopupMenuTheme` | surfaces `card` (menus) / inverse (snackbar), radius 16 (menus) |
| `FloatingActionButtonTheme` | standard 56, radius 16, `primaryContainer`; no extended FAB in lists |
| `AppBarTheme` / `TenturaTopBar` | bg `bg` (not white), no elevation, scrolled-under tint off; see §6.1 for the large-title variant |
| `IconTheme` | colour `icon`, size 24 |

## 6. Shared components (`design_system/components/`)

Extend existing widgets; do not add parallel ones (owner rule: reuse contract).

1. **Root page title** — `TenturaTopBar` stays a fixed `PreferredSizeWidget` (action row: icons + profile avatar, no title text on root screens). The large title is a separate **`TenturaPageTitle`** widget (+ `TenturaPageTitle.sliver`) placed at the top of the scroll content: title in `TenturaText.pageTitle(context)`, optional one-line subtitle (`bodySmall` muted, e.g. "1 needs you · 2 in progress") and optional trailing control (setup chip). It scrolls away with content; **no collapsing animation** in this epic (would need sliver/controller integration per tab — out of scope). When the title has scrolled off, the action row shows the title in `titleLarge` (simple `ScrollNotification` threshold inside the screen's existing scroll view — implemented per screen epic). Pushed screens keep the regular bar.
2. **`TenturaTechCard`** — borderless `card` surface, radius 24, padding 16; add `TenturaTechCard.attention` (attention container + `onAttentionContainer`) and `TenturaInsetBox` (inset / attentionInset with optional dark border, radius 16).
3. **Counters and badges** — audit **every** Material `Badge`, dot and custom counter (≈40 `Badge(` sites in `features/` + `ui/`, nav items such as `conversations_navbar_item.dart`), not only `TenturaCountBadge`. **`TenturaCountBadge`** — two variants only: `.attention` (20 px pill `attentionCounter`) and `.neutral` (20 px pill `neutralCounter`); tabular figures, 12/16 semibold, 6 px padding. Section headers and tab labels take a count through these; middot counts ("· 3") only inside card subtitles. Update `TenturaTabCountStyle` accordingly.
4. **`TenturaStatusPill`** (new variant of `TenturaStatusText`, not a new family) — 24 px full-radius pill with 6 px dot for lifecycle status in **detail headers** ("Looking for helpers"). List rows keep plain status text/eyebrows. Requires D1.
5. **`TenturaAvatar`** — always circular (drop shape clipping for photos and initials), sizes per §4.3, initials 14/20 600 (scaled for big), swatches §2.6; optional 1 px `photoHairline` on photos. `TenturaAvatarStack` / `OverlappingPeopleAvatars`: 24 px, 2 px `card` ring, 6 px overlap, later avatar painted on top, container `isolation` equivalent (no paint over siblings like the nav bar).
6. **Category tile** — keep the expressive scalloped "cookie" shape (M3 shape library) **only** for request-category icon tiles: 44 px, `inset`-tone fill per category (or `brandContainer`), icon 20–24 px; finished/archived: `finishedTile`. Implement with `ShapeBorder` (M3 `MaterialShapes` if available in the Flutter version; otherwise a polar-curve `ShapeBorder` like the mockups) — decide in U7.
7. **`TenturaPhoto`** (new presentation layer **beneath** the existing media adapters — `BeaconImage` (`ui/widget/beacon_image.dart`) keeps ordered media, aspect reservation, BlurHash, error states, injectable providers and gallery navigation; it renders through `TenturaPhoto` instead of its own clip) — radius token, 1 px inset `photoHairline`, `BoxFit.cover`, `alignment` default `Alignment(0, -0.4)` (≈ "center 30 %", keeps faces/pets), aspect presets: thumbnail 1:1 (64), list collage 16:9 with 4 px gutters and 12/4 outer/inner radii, desktop feature 8:3, recent-item 3:2. Helper `TenturaPhotoCollage(images:, maxTiles: 3)` with a "+N" overlay tile (semantics label "N more photos", opens the gallery at index maxTiles). Crop (`cover`) in list collages and thumbnails; contain in the full-screen gallery. Loading = BlurHash or `inset` fill; error = `inset` + broken-image icon 20 `icon`. Replaces ad-hoc `ClipRRect`+`Image` in feature code over the screen epics.
8. **Setup chip** — `TenturaSetupChip(count:)`: 28 px, neutral `inset` fill, bell icon, `labelLarge`, neutral counter; opens the existing notifications / "Find me by email" sheet. Replaces top-of-list banners (behaviour change happens in the Requests screen epic; the component lands here).
9. **Lifetime indicator** — `TenturaLifetimePill` (hourglass + "2 d left", neutral; attention when < 24 h) and `TenturaLifetimeBar` (4 px, `primary` on `inset`).
10. **`TenturaSectionHeader`** — `sectionTitle` + optional count badge (attention/neutral) + optional muted subtitle, aligned to the gutter; `headingGap` below.

## 7. Rules, docs, lints, skill

Update `docs/tentura-design-system.md`, `.cursor/rules/tentura-design-system.mdc`, `.claude/skills/material-3-flutter/SKILL.md` **and** `.agents/skills/material-3-flutter/` (both copies; or make one canonical and the other a pointer). **Each rule change lands in the same unit as the code it describes** (U4 badges rule, U7 cards rule, U9 tabs rule, U2 type floors); U11 only reconciles the summary tables:

- Principle 2 (statuses = plain text): keep for list rows; allow `TenturaStatusPill` in detail headers (D1). The `no_operational_pill_widgets_in_beacon_view` lint bans named Material classes only (`Chip`, `FilterChip`, …) — **no allow-list needed and the Material ban stays**; update its doc text/tests to mention `TenturaStatusPill` as the sanctioned way.
- Principle 3 (flat record cards with 1 px border) → **borderless tonal cards** (`card` on `bg`), radius 24; nested content uses `TenturaInsetBox`, never a nested card.
- Principle 5 (tabs 13 px, 2 px indicator) → 14 px labels, 48 px, 3 px rounded indicator.
- Principle 6 (badges brand) → badges are **attention** (decisions) or **neutral** (collection sizes); error red never used for badges.
- Principle 8 (avatars) → circles only; sizes §4.3; shapes only on category tiles.
- New: **attention semantics** (§2.4), **tonal steps rule** (§2.1), **photo treatment** (§6.7), **one filled button per card/state; attention-filled only inside attention containers**.
- Type table and hard floors per §3.2; token summary table per §2.
- Lints: no new lint required; `no_inline_font_size`, `no_operational_raw_color`, `no_raw_edge_insets`, `no_raw_border_radius` keep enforcing. Optional follow-up lint: `no_raw_image_clip` (flag `ClipRRect` around `Image`/`CachedNetworkImage` in features → use `TenturaPhoto`).

## 8. Tests

- `test/design_system/tentura_color_palette_test.dart`: add every new pair, including **attention-coloured text** on `bg`/`card`/`attentionInset` and `warn` on `bg`/`card` — `text`/`textMuted`/`textFaint` on `bg`, `card`, `inset`, `attentionContainer`, `attentionInset`; `onAttention` on `attention`; `onAttentionContainer` on `attentionContainer`; `onNeutralCounter` on `neutralCounter`; `onAttentionCounter` on `attentionCounter`; `onSelection` on `selection`; avatar `on`/`container` pairs; `icon` on `bg`/`card`/`navSurface` ≥ 3:1 (non-text). Add a **tonal-step test** on the **actually adjacent** surfaces with pair-specific minimum contrast ratios: light bg↔card ≥ 1.10, card↔inset ≥ 1.18, bg↔navSurface ≥ 1.10, frame↔bg ≥ 1.07; dark bg↔card ≥ 1.20, card↔inset ≥ 1.14, frame↔bg ≥ 1.08, frame↔card ≥ 1.10, bg↔navSurface ≥ 1.12 (values = the approved palette minus a small margin, so regressions toward stock M3 tones fail). Visual sign-off stays in U12.
- `tentura_theme_test.dart`: button heights/radii/text styles, chip size, badge colours, nav bar colours/divider/filled selected icon, tab metrics.
- Token tests (`tentura_tokens_window_class_test.dart`, avatar size tests): new values per window class.
- Component tests (structural, no goldens): `TenturaCountBadge` variants, `TenturaStatusPill`, `TenturaPhoto` (hairline, radius, alignment), `TenturaPhotoCollage` (+N), avatar always circular, avatar stack paint order, `TenturaTopBar.root` collapse.
- Feature tests that assert Inter, font sizes 13/15 or specific heights will break — fix them to read from theme roles (search: `'Inter'` in `test/` — ~10 files today; `fontSize` assertions). Watch the ListView narrow+2x trap (larger body text can unbuild items below long headers in widget tests).
- Always run through `scripts/run_with_test_cleanup.sh` / `scripts/run_tests.sh`; serial wrapped runs. Every unit's acceptance: `client-gates` + `client-affected` green, `check-custom-lints.sh` clean, plus a browser check (compact 375×667 RU at 2× text, regular 1024, expanded 1440) for units that change layout-affecting metrics (U2, U3, U4, U5, U7, U9).

## 9. Implementation units (beads), in order

Each unit is independently landable, keeps the app working, and lands visible (no feature gate: no legacy users; client is web-only). Executor routing: theme/token units are medium UI → Alloy; doc unit → any.

| # | Unit | Scope | Acceptance |
|---|---|---|---|
| U0 | **Roboto Flex spike** — *folded into U2 at bead filing*: U2 bundles the subset variable font and every `TenturaText`/`TextTheme` style sets **both** `fontWeight` and `fontVariations: [FontVariation('wght', w)]` (+ `wdth` 100), which renders the same on all renderers; the payload numbers and the WASM visual check move into U2's acceptance and the post-epic QA ticket | Bundle Roboto Flex (subset) behind a debug flag; render weights 400–700, `wdth` 100, Latin + Cyrillic on web WASM release build; measure font bytes and first-paint impact | Note in `docs/plans/` with screenshots: weights distinct, no synthetic bold, Cyrillic OK; decision variable vs static instances; payload numbers |
| U1a | **Tertiary/secondary consumers audit** | Exhaustive grep of `tertiary*` / `secondary*` in `lib/` outside `design_system/` and outside the Field/graph (the Field part is U1b); migrate each consumer **by meaning** to `tt.good` / `tt.goodContainer` / brand / explicit tokens while the scheme still maps tertiary = good, so nothing changes visually yet. Known sites: `features/beacon/ui/widget/coordination_ui.dart`, `features/beacon_view/ui/widget/activity_list.dart`, `features/beacon_view/ui/widget/unified_forward_row.dart`, `ui/widget/basic_chat_body.dart`, `ui/widget/card_triage_action_row.dart`, `features/profile_view/ui/widget/profile_shared_beacons_sliver.dart`, `features/beacon_threads/ui/widget/room_message_tile.dart`, `features/inbox/ui/widget/inbox_watchlist_row.dart` | grep outside `design_system/` and the Field/graph finds no `colorScheme.tertiary*` / `scheme.tertiary*`; existing tests green; add `tt.goodContainer`/`onGoodContainer` getters |
| U1b | **Field colour roles** (= screens plan, Field section, bead F1) | `TenturaFieldBackdropColors` → `TenturaFieldColors` with semantic Field roles; Field + graph stop reading `tertiary`/`secondary` | see screens plan F1 acceptance |
| U1 | **Palette** | New roles §2 in `TenturaColorPalette` (both modes), remove/rename superseded ones, `toColorScheme()` remap (tertiary = attention, `good` custom only), `TenturaTokens.fromPalette`, avatar swatches §2.6; audit the 2 `colorScheme.tertiary` + 1 `tertiaryContainer` usages → `tt.good`; harmonisation check of capability/tag tints against new `bg`/`card` | Contrast + tonal-step tests green; app runs; no hex outside palette |
| U2 | **Typography** | Roboto Flex assets (per U0), `TenturaText` + `baseTextTheme` scale §3.2, new helpers (`pageTitle`, `detailTitle`, `sectionTitle`, `cardTitle`, `meta`, `eyebrow`), retire `typeLabel`/`navLabel` | Theme test asserts sizes/weights/heights; feature tests updated; RU 375×667 check of 5 dense screens |
| U3 | **Shape/spacing/size tokens** | §4 into `tentura_radii.dart`, `tentura_spacing.dart`, `tentura_tokens.dart` presets per window class | Token tests; no raw numbers added in features |
| U4 | **Buttons, chips, badges** | §5 button themes, attention style helper, chip theme, badge theme; `TenturaCountBadge` attention/neutral; `TenturaTabCountStyle` | Theme + component tests |
| U5 | **Navigation chrome** | `NavigationBarTheme` (white/dark surface, divider, filled selected icons — add filled icon variants to nav items), `NavigationRailTheme` + FAB slot (`HomeRailFrame`), `frame` colour behind rail | Widget test: selected icon filled, divider present, no shadow; desktop rail shows FAB |
| U6 | **Root page title** | `TenturaPageTitle` (+ sliver) §6.1; adopt on the four home roots (title + subtitle at the top of the existing scroll view; root action row loses its title text) | Widget tests: title present at top, scrolls with content, action row title appears past the threshold; RU 375 px no overflow |
| U7 | **Cards and surfaces** | `TenturaTechCard` borderless + `.attention`, `TenturaInsetBox`, sheets/dialogs/inputs/dividers/list tiles §5; category tile shape | Component tests; dark tonal steps visible in shots |
| U8 | **Avatars** | Circular `TenturaAvatar`, sizes, swatches, stack ring/overlap/paint order | Avatar tests updated (initials grapheme tests keep passing) |
| U9 | **Tabs** | `TenturaUnderlineTabs` metrics §5 (48 px, 14 px, 3 px indicator = label width), counts via `TenturaCountBadge` | Underline tabs tests updated |
| U10 | **Photo primitives** | `TenturaPhoto` under `BeaconImage` (contracts preserved), `TenturaPhotoCollage`, `TenturaLifetimePill/Bar`, `TenturaSetupChip`, `TenturaStatusPill`, `TenturaSectionHeader` updates (components only; screen adoption happens in screen epics) | Component tests |
| U11 | **Docs, rules, skill, lint allow-list** | §7 | Docs match code; lints green |
| U12 | **Visual QA sweep** | `shots.js` 2-width sweep light+dark of all home tabs + Request + Post + Profile; compare against mockup tonal steps; file follow-ups to screen epics | Screenshot set attached to #1387; regressions filed |

Dependencies: U1a + U1b → U1 (remap only after every consumer is migrated); U0 → U2; U1 → U4, U5, U7, U8; U2 → U4, U5, U6, U9, U10 (typography consumers); U3 → U4–U10; U4 → U9, U10; U11 after U1–U10; U12 last. D1 and D2 must be settled before U2/U10 dispatch — this plan assumes the recommendations (D1 yes, D2 16) unless the owner overrides. Deprecated aliases (`surface`, `surfaceSunken*`, `typeLabel`, `navLabel`) keep every unit independently landable; U12 removes them.

## 10. Risks and mitigations

| Risk | Mitigation |
|---|---|
| Larger text (body 15→16, meta 13→14) overflows dense rows and breaks layout tests | U2 runs the RU 375×667 check and the narrow+2x widget-test sweep; fix with wrapping, not smaller type |
| Variable font weights mis-render on skwasm | U0 decides; static instances fallback |
| Font payload grows (Roboto Flex is large) | Subset + drop unused axes; budget in U0 |
| `tertiary` meaning flips (good → attention) | 19 hits in 14 feature files incl. graph/constellation; U1 migrates each by meaning before the remap; palette test pins `tertiary == attention`; Field regression check |
| Badge colour change confuses existing "count" semantics | U4 classifies every badge/dot/counter site (`TenturaCountBadge` 8, Material `Badge` ≈40, nav items) into neutral (default) / attention (opt-in) in the same unit |
| Borderless cards lose separation on some screens that relied on borders over `surface` | Tonal-step test + U12 sweep; cards must sit on `bg`, never on `card` |
| Field graph colours clash with new surfaces | Out of scope; U12 checks Field screens and files follow-ups |
| Tests pinned to Inter / old sizes | Update to theme roles; no goldens |

## 11. After this epic: per-screen redesign epics (each its own plan + mockups)

Ordered by impact; each reuses the components above and the mockups on the canvas:

1. Requests list (sections, "Needs you" attention card, setup chip replaces banners, filter chips, desktop centred column).
2. Request screen (attention offer panel, compact info rows, photo strip, two-pane desktop with 400 px Discussion).
3. Activity ("For you" card with one primary action, decision-pending rows, dismissible rows).
4. Posts + Post (photo collages, lifetime pill/bar, replies with media, desktop feed + side column).
5. People + Profile (rows, tags, mutual contacts, desktop list | profile).
6. Remaining screens (Settings, Forward picker, Field chrome, sheets) — sweep.

## 12. Open decisions for the owner (recommendations first)

| # | Decision | Recommendation |
|---|---|---|
| D1 | Allow a status **pill** in detail headers (current principle: statuses are plain text) | **Yes**, `TenturaStatusPill` only in detail headers; list rows keep plain status/eyebrow text |
| D2 | Body text 16 (M3/B2) vs current 15 | **16**; meta 14 |
| D3 | Icon set: keep Material Icons (outlined; filled for the active nav item) vs move to Material Symbols variable font (true 1.75 stroke) | **Keep Material Icons** now; Symbols is a separate, optional follow-up (extra font payload) |
| D4 | Keep `warn` amber alongside coral attention | **Keep**: attention = your decision; warn = risk/deadline |
| D5 | Rollout: land units straight to main (visible as they land) vs gate behind a flag until U9 | **Straight to main** in one block (no users yet; avoids double styling); bump client version per lander rule |
| D6 | Desktop shell frame + rounded panes as a theme-level change (U5) vs inside screen epics | **Frame colour + rail in U5**; rounded panes per screen epic |

## 13. Review log

**Rev 2 — Astra (gpt-6-astra, medium), 2026-12-05.** All 13 findings accepted:
1. Light attention text on `attentionContainer` 4.43:1 → `attention` `#A8361C` (5.08); text-on-container rule; `warn` on `inset` restricted; `addTagOutline` `#7A848E` (3.11).
2. Dark `frame` = `card` (1.00:1) → `frame` `#161C22` + `paneBorder` on dark panes; pair-specific tonal-step thresholds on actually adjacent surfaces.
3. "3 tertiary usages" was false → exhaustive audit (19 hits / 14 files incl. graph + Field), migrate by meaning before remap.
4. Missing old→new mapping → §2.7 incl. reversed `outline` semantics, aliases, inverse roles, `copyWith`/`lerp`, tone enum.
5. Typography slots → all 15 slots; slot semantics kept (`bodyMedium` = body, `bodySmall` = meta); window-class-aware title API; deprecated aliases.
6. Static font fallback can't declare 650 → 650 → 600 in static fallback; explicit `opsz` policy; glyph checks.
7. Custom overrides → `HomeBottomNavigationBar`, extended + pushed-route rail, `TenturaCommandButton`, `TenturaTechCardStatic` named.
8. Attention vs deadlines → lifetime < 24 h uses `warn`; unread = neutral; neutral default, attention opt-in; all badges audited.
9. Collapsing title → no collapse; `TenturaPageTitle` scrolls with content; per-screen threshold title.
10. Logical px, minimum sizes vs scalable content, ≥ 48 hit targets; split admission by available width.
11. `TenturaPhoto` sits under `BeaconImage`; crop/contain, +N semantics, loading/error; collage outer radius = 12.
12. Sequencing → U2 deps, aliases until U12, rules land with code, gates + browser checks per unit.
13. Lint needs no allow-list; both skill copies updated.
