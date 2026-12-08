---
name: material-3-flutter
description: >
  Build and review Tentura's Flutter client UI as a Material Design 3 +
  design-system specialist. Activate for ANY work touching widgets, layout,
  theming, colors, typography, spacing, or shared components under
  packages/client (features/**/ui, ui/**, design_system/**). Route all styling
  through the existing design system — never invent raw visual constants in
  feature UI.
---

# Material 3 + Tentura design system (Flutter client)

Tentura already ships a Material 3 theme and a design system. Your job is to
**use it**. The app theme (`TenturaTheme.light/dark` in
`packages/client/lib/design_system/tentura_theme.dart`) is built with
`useMaterial3: true` from a single colour source,
`TenturaColorPalette.light/dark` in `design_system/tentura_colors.dart` (every
`ColorScheme` role mapped explicitly — no `fromSeed`), plus a `TenturaTokens`
`ThemeExtension` for operational density. New colours go into the palette
(both modes), never into feature code.

Read `docs/tentura-design-system.md` before non-trivial UI changes.
Before writing any new widget class, look its role up in that doc's
"Components by role" table and grep the client for an existing one; extend it
instead of adding a parallel widget (AGENTS.md: "Reuse before you create").

## Core tools (import the barrel)

```dart
import 'package:tentura/design_system/tentura_design_system.dart';
```

- **Colors** → semantic `ColorScheme` roles (`Theme.of(context).colorScheme.*`:
  `primary`/`onPrimary`, `surface`, `onSurfaceVariant`, `outline`, `error`, …)
  and the `context.tt` tokens (`tt.info/attention/good/warn/danger`, `tt.divider`,
  `tt.textMuted`, …). Pair `onX` foreground with its `X` background.
- **Typography** → `TenturaText.*` (e.g. `TenturaText.title`, `bodySmall`,
  `status`, `typeLabel`) or `Theme.of(context).textTheme.*`. Never a bare
  `fontSize:`.
- **Spacing / sizes** → `context.tt` density tokens: `cardPadding`, `cardGap`,
  `rowGap`, `sectionGap`, `iconTextGap`, `avatarTextGap`, `tightGap`,
  `screenHPadding`, `iconSize`, `avatarSize`, `buttonHeight`. Read the active
  `WindowClass` values from tokens. Use `TenturaText.pageTitle` / `detailTitle`
  for responsive title sizes.
- **Radius** → `tt.cardRadius`, `tt.buttonRadius`, or `TenturaRadii.*`.
- **Components** → prefer the existing `Tentura*` widgets in
  `design_system/components/`: `TenturaAvatar`, `TenturaCommandButton`,
  `TenturaCountBadge`, `TenturaHairlineDivider`, `TenturaStatusText`,
  `TenturaStatusPill`, `TenturaMetaText`, `TenturaTypeLabel`, `TenturaTextAction`,
  `TenturaTechCard`, `TenturaUnderlineTabs`.

## When creating UI

1. Reach for a `Tentura*` component first; then a themed Material 3 component
   (`FilledButton`, `OutlinedButton`, `NavigationBar`, `Card`, `ListTile`,
   `Chip`, `Badge`) — they are already styled by `TenturaTheme`. Do **not**
   hand-roll a `Container` with manual decoration when a themed widget exists.
2. Source every color from a `ColorScheme` role or `context.tt`; every gap /
   padding / radius from a token; every text style from `TenturaText.*` /
   `textTheme`.
3. Keep tap targets ≥ 48dp, honor text scaling (never set
   `TextScaler.noScaling` app-wide), and keep contrast ≥ 4.5:1.
4. Use `const` constructors and decompose large `build` methods into small
   private widgets.

## When reviewing UI

- Color pairing correct (`onX` on `X`); no arbitrary colors.
- Type uses the right scale role; no inline `fontSize`.
- Spacing / radius come from tokens, not magic numbers.
- Material 3 component used instead of a bespoke equivalent.
- Tap targets, semantics labels, and text-scale behavior are intact.
- **Attention semantics** reserve tertiary for decisions awaiting the viewer.
  Badges default to neutral. Use one filled action per card state and use
  `TenturaButtonStyles.attention(context)` only inside attention containers.
- **Tonal-step rule.** Keep visible steps from `bg` to `card` to `inset`, from
  `bg` to `navSurface`, and from `frame` to pane in both themes. Use
  `TenturaInsetBox` inside cards and `paneBorder` for dark panes on `frame`.
- **Status** uses `TenturaStatusPill` only in detail headers and
  `TenturaStatusText` or eyebrows in rows.
- **Photos** use `TenturaPhoto` / `TenturaPhotoCollage` for the tokenized radius,
  inset hairline and crop. Use existing media adapters for loading and gallery
  behavior.

## When refactoring UI

- Replace literals with the nearest existing token. Minor visual deltas are
  acceptable if they don't change layout and move toward the MD3 / token scale.
- **If no token fits, add it to the design system first** (`tentura_spacing.dart`
  + `tentura_tokens.dart`, or `tentura_radii.dart`), then use it. Never inline a
  raw constant to "get it done".
- Migrate stray Material 2 patterns only when trivially safe; otherwise leave
  them and note it.

## Forbidden patterns (enforced by `tentura_lints` via `dart analyze`)

| Pattern | Lint | Scope |
|---|---|---|
| `Color(0x…)`, `Colors.*` (except `Colors.transparent`) | `no_operational_raw_color` | beacon_view / my_work / inbox |
| `TextStyle(…)` literal | `no_operational_raw_text_style` | beacon_view / my_work / inbox |
| inline `fontSize:` | `no_inline_font_size` | features/** , ui/** |
| `EdgeInsets.*(<number>)` | `no_raw_edge_insets` | features/** , ui/** |
| `BorderRadius`/`Radius.*(<number>)` | `no_raw_border_radius` | features/** , ui/** |
| Material `Chip`/`Badge`/`SegmentedButton` on beacon detail | `no_operational_pill_widgets_in_beacon_view` | beacon_view |

Design-system files and the package's own `test/` tree are exempt.

## Required checks before final answer

1. `cd packages/client && flutter analyze --no-fatal-warnings --no-fatal-infos`
   — no new violations in files you touched.
2. Wrap client tests (never bare `flutter test`):
   `cd packages/client && ../../scripts/run_with_test_cleanup.sh --timeout 45m -- flutter test` — green.
3. For a new/changed **reusable** component, add or update a structural widget test (finders, sizes, token colours). **Never** golden/pixel tests — they are banned (`.cursor/rules/no-golden-tests.mdc`).
4. If you added a token or lint, wrap `cd packages/tentura_lints && ../../scripts/run_with_test_cleanup.sh --timeout 10m -- dart test`.
