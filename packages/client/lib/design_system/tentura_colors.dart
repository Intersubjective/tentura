import 'package:flutter/material.dart';

import 'tentura_capability_colors.dart';

/// Container + on-container pair (avatar hues, capability groups, …).
typedef TenturaSwatch = CapabilitySwatch;

/// Colour choices for the area behind chat bubbles.
enum TenturaChatTint { neutral, sand, sage, rose, lilac }

/// Fill of the chat area and the ink of the pattern drawn over it. `swatch`
/// names the tint in a picker: a dark `base` alone has no visible hue there.
typedef TenturaChatTintColors = ({Color base, Color pattern, Color swatch});

/// THE colour source of truth for the Tentura client.
///
/// Every colour the app paints is defined once here, for light and dark.
/// `TenturaTheme` builds the full Material [ColorScheme] from it (no
/// `ColorScheme.fromSeed` — every role is mapped explicitly, see
/// [toColorScheme]) and `TenturaTokens` / [TenturaCapabilityColors] read their
/// colours from it. Feature code never sees these hex values directly: it uses
/// `Theme.of(context).colorScheme.*` or `context.tt.*`.
///
/// ## Re-theming
///
/// * **Change the brand colour:** edit [brand], [onBrand], [brandContainer],
///   and [onBrandContainer] in [light] and [dark]. [brandBorder] blends the
///   brand over the card automatically. Primary actions, links, focus,
///   outgoing chat bubbles and the "info" tone all follow.
/// * **Change the neutral feel:** edit the surface, divider, and text roles.
/// * Keep contrast: `text`/`textMuted`/`textFaint` ≥ 4.5:1 on [bg] and
///   [card]; `textMuted`/`textFaint` also on [inset] and on a
///   hovered row (onSurface at 8% over [card]);
///   `onBrand` ≥ 4.5:1 on [brand]; each `on*Container` ≥ 4.5:1 on its
///   container. `test/design_system/tentura_color_palette_test.dart` enforces
///   this, so a palette edit that breaks readability fails CI.
@immutable
class TenturaColorPalette {
  const TenturaColorPalette({
    required this.brightness,
    required this.brand,
    required this.onBrand,
    required this.brandContainer,
    required this.onBrandContainer,
    required this.bg,
    required this.card,
    required this.inset,
    required this.insetStrong,
    required this.frame,
    required this.navSurface,
    required this.navDivider,
    required this.paneBorder,
    required this.divider,
    required this.chipInCard,
    required this.chipInCardBorder,
    required this.photoHairline,
    required this.icon,
    required this.outline,
    required this.outlineVariant,
    required this.addTagOutline,
    required this.selection,
    required this.onSelection,
    required this.attention,
    required this.onAttention,
    required this.attentionContainer,
    required this.onAttentionContainer,
    required this.attentionInset,
    required this.attentionInsetBorder,
    required this.attentionCounter,
    required this.onAttentionCounter,
    required this.neutralCounter,
    required this.onNeutralCounter,
    required this.finishedTile,
    required this.onFinishedTile,
    required this.text,
    required this.textMuted,
    required this.textFaint,
    required this.good,
    required this.goodContainer,
    required this.onGoodContainer,
    required this.warn,
    required this.warnContainer,
    required this.onWarnContainer,
    required this.danger,
    required this.onDanger,
    required this.dangerContainer,
    required this.onDangerContainer,
    required this.scrim,
    required this.chatTints,
    required this.avatarHues,
    required this.capabilities,
  });

  final Brightness brightness;

  // --- Brand -----------------------------------------------------------------

  /// Primary actions, links, selection, focus and the "info" tone.
  final Color brand;

  /// Text / icons on [brand].
  final Color onBrand;

  /// Brand-toned fills such as the outgoing chat bubble.
  final Color brandContainer;

  /// Text / icons on [brandContainer].
  final Color onBrandContainer;

  /// Hairline that marks "mine" / brand-tinted outlines.
  Color get brandBorder => Color.alphaBlend(brand.withValues(alpha: 0.4), card);

  // --- Neutrals --------------------------------------------------------------

  /// Scaffold / page background.
  final Color bg;

  /// Cards, sheets, dialogs, bars.
  final Color card;

  /// Recessed fills for incoming bubbles, inputs, and hover.
  final Color inset;

  /// Stronger recessed fill for tracks, skeletons, and avatar fallback.
  final Color insetStrong;

  final Color frame;
  final Color navSurface;
  final Color navDivider;
  final Color paneBorder;
  final Color divider;
  final Color chipInCard;
  final Color chipInCardBorder;
  final Color photoHairline;
  final Color icon;

  /// M3 control frame and its quieter decorative counterpart.
  final Color outline;
  final Color outlineVariant;
  final Color addTagOutline;

  Color get border => divider;
  Color get borderSubtle => divider;
  Color get borderStrong => outline;

  final Color selection;
  final Color onSelection;

  /// An action or status that needs the viewer's decision.
  final Color attention;
  final Color onAttention;
  final Color attentionContainer;
  final Color onAttentionContainer;
  final Color attentionInset;
  final Color attentionInsetBorder;
  final Color attentionCounter;
  final Color onAttentionCounter;
  final Color neutralCounter;
  final Color onNeutralCounter;
  final Color finishedTile;
  final Color onFinishedTile;

  final Color text;

  /// Secondary text (≥ 4.5:1 on [bg], [card] and [inset]).
  final Color textMuted;

  /// Tertiary text — hints, timestamps, day headers, card meta — and
  /// decorative glyphs. It is used for text, so it keeps ≥ 4.5:1 on [bg],
  /// [card], [inset] and a hovered row (WCAG 1.4.3); it stays
  /// lighter than [textMuted]. Use it opaque — no extra alpha on top.
  final Color textFaint;

  // --- Semantic tones --------------------------------------------------------

  final Color good;
  final Color goodContainer;
  final Color onGoodContainer;
  final Color warn;
  final Color warnContainer;
  final Color onWarnContainer;
  final Color danger;
  final Color onDanger;
  final Color dangerContainer;
  final Color onDangerContainer;

  final Color scrim;

  /// Chat backgrounds. Text sits directly on them (system lines, empty
  /// states), so every text tier and [brand] keep ≥ 4.5:1 on each base, and
  /// [textMuted] on the pattern ink too.
  final Map<TenturaChatTint, TenturaChatTintColors> chatTints;

  /// Deterministic per-person colours for initials avatars.
  final List<TenturaSwatch> avatarHues;

  /// Capability-group tints.
  final TenturaCapabilityColors capabilities;

  /// Alias: info tone == brand.
  Color get info => brand;

  /// Ink for person-path edges on the Field canvas.
  Color get graphEdgePath => brightness == Brightness.dark
      ? const Color(0xFF94A3B8)
      : const Color(0xFF52637A);

  /// Glow of recent activity on the Field canvas.
  Color get activityGlow => brightness == Brightness.dark
      ? Color.lerp(graphEdgePath, brand, 0.5)!
      : const Color(0xFF2A9BE0);

  /// Outline for private Field entries without a Tentura account.
  Color get graphPhantomAccent => brightness == Brightness.dark
      ? const Color(0xFFC4B5FD)
      : const Color(0xFF6D28D9);

  /// Picks a stable avatar hue for [key] (usually a user id).
  TenturaSwatch avatarHueFor(String key) {
    // FNV-1a + a 32-bit finaliser: ids share long prefixes, and a plain
    // polynomial hash clustered them on two or three hues.
    var hash = 0x811c9dc5;
    for (final unit in key.codeUnits) {
      hash = _mul32(hash ^ unit, 0x01000193);
    }
    hash ^= hash >> 16;
    hash = _mul32(hash, 0x7feb352d);
    hash ^= hash >> 15;
    hash = _mul32(hash, 0x846ca68b);
    hash ^= hash >> 16;
    return avatarHues[hash % avatarHues.length];
  }

  /// 32-bit wrapping multiply that stays exact on the JS target (doubles):
  /// no intermediate exceeds 2^48.
  static int _mul32(int a, int b) {
    final lo = (a & 0xffff) * b;
    final hi = (((a >> 16) & 0xffff) * b) & 0xffff;
    return (lo + (hi << 16)) & 0xffffffff;
  }

  /// Full Material 3 [ColorScheme]; every role is mapped explicitly.
  ColorScheme toColorScheme() => ColorScheme(
    brightness: brightness,
    primary: brand,
    onPrimary: onBrand,
    primaryContainer: brandContainer,
    onPrimaryContainer: onBrandContainer,
    primaryFixed: brandContainer,
    primaryFixedDim: brandContainer,
    onPrimaryFixed: onBrandContainer,
    onPrimaryFixedVariant: onBrandContainer,
    secondary: brand,
    onSecondary: onBrand,
    secondaryContainer: selection,
    onSecondaryContainer: onSelection,
    secondaryFixed: selection,
    secondaryFixedDim: selection,
    onSecondaryFixed: onSelection,
    onSecondaryFixedVariant: onSelection,
    tertiary: attention,
    onTertiary: onAttention,
    tertiaryContainer: attentionContainer,
    onTertiaryContainer: onAttentionContainer,
    tertiaryFixed: attentionContainer,
    tertiaryFixedDim: attentionContainer,
    onTertiaryFixed: onAttentionContainer,
    onTertiaryFixedVariant: onAttentionContainer,
    error: danger,
    onError: onDanger,
    errorContainer: dangerContainer,
    onErrorContainer: onDangerContainer,
    surface: bg,
    onSurface: text,
    onSurfaceVariant: textMuted,
    surfaceDim: inset,
    surfaceBright: card,
    surfaceContainerLowest: card,
    surfaceContainerLow: card,
    surfaceContainer: card,
    surfaceContainerHigh: inset,
    surfaceContainerHighest: insetStrong,
    outline: outline,
    outlineVariant: outlineVariant,
    shadow: scrim,
    scrim: scrim,
    inverseSurface: brightness == Brightness.light
        ? const Color(0xFF2D3135)
        : const Color(0xFFE0E2E8),
    onInverseSurface: brightness == Brightness.light
        ? const Color(0xFFEEF1F6)
        : const Color(0xFF2D3135),
    inversePrimary: brightness == Brightness.light ? dark.brand : light.brand,
    surfaceTint: Colors.transparent,
  );

  // ===========================================================================
  // LIGHT
  // ===========================================================================

  static const light = TenturaColorPalette(
    brightness: Brightness.light,
    brand: Color(0xFF006493),
    onBrand: Color(0xFFFFFFFF),
    brandContainer: Color(0xFFC9E6FF),
    onBrandContainer: Color(0xFF001E30),
    bg: Color(0xFFEFF3F8),
    card: Color(0xFFFFFFFF),
    inset: Color(0xFFE3E9F0),
    insetStrong: Color(0xFFD3DCE5),
    frame: Color(0xFFDDE4EC),
    navSurface: Color(0xFFFFFFFF),
    navDivider: Color(0xFFD3DCE5),
    paneBorder: Color(0xFFD5DEE8),
    divider: Color(0xFFE3E9F0),
    chipInCard: Color(0xFFE3E9F0),
    chipInCardBorder: Color(0xFFD3DCE5),
    photoHairline: Color(0x0F000000),
    icon: Color(0xFF46515B),
    outline: Color(0xFF71787E),
    outlineVariant: Color(0xFFC1C7CE),
    addTagOutline: Color(0xFF7A848E),
    selection: Color(0xFFD2E5F5),
    onSelection: Color(0xFF0C1D29),
    attention: Color(0xFFA8361C),
    onAttention: Color(0xFFFFFFFF),
    attentionContainer: Color(0xFFFFDBD1),
    onAttentionContainer: Color(0xFF3A0B01),
    attentionInset: Color(0xFFFFF1EC),
    attentionInsetBorder: Colors.transparent,
    attentionCounter: Color(0xFFFFDAD1),
    onAttentionCounter: Color(0xFF7C2410),
    neutralCounter: Color(0xFFE3E9F0),
    onNeutralCounter: Color(0xFF40484F),
    finishedTile: Color(0xFFE3E9F0),
    onFinishedTile: Color(0xFF52606D),
    text: Color(0xFF181C20),
    textMuted: Color(0xFF465563),
    textFaint: Color(0xFF586673),
    good: Color(0xFF047857),
    goodContainer: Color(0xFFB7F1C4),
    onGoodContainer: Color(0xFF00210C),
    warn: Color(0xFFB45309),
    warnContainer: Color(0xFFFEF3C7),
    onWarnContainer: Color(0xFF92400E),
    danger: Color(0xFFBA1A1A),
    onDanger: Color(0xFFFFFFFF),
    dangerContainer: Color(0xFFFFDAD6),
    onDangerContainer: Color(0xFF410002),
    scrim: Color(0xFF000000),
    chatTints: {
      TenturaChatTint.neutral: (
        base: Color(0xFFDFE3E7),
        pattern: Color(0xFFCED4DA),
        swatch: Color(0xFFC3CAD2),
      ),
      TenturaChatTint.sand: (
        base: Color(0xFFEBE4D6),
        pattern: Color(0xFFDDD4C1),
        swatch: Color(0xFFE3CD9B),
      ),
      TenturaChatTint.sage: (
        base: Color(0xFFDAE6DB),
        pattern: Color(0xFFC9D9CB),
        swatch: Color(0xFFA9D0AF),
      ),
      TenturaChatTint.rose: (
        base: Color(0xFFF1E1DE),
        pattern: Color(0xFFE5D0CC),
        swatch: Color(0xFFEDB5AD),
      ),
      TenturaChatTint.lilac: (
        base: Color(0xFFE5E0EF),
        pattern: Color(0xFFD6CFE5),
        swatch: Color(0xFFC4ADEB),
      ),
    },
    avatarHues: [
      TenturaSwatch(
        container: Color(0xFFD5E3FF),
        onContainer: Color(0xFF001B3C),
      ),
      TenturaSwatch(
        container: Color(0xFFC4E7FF),
        onContainer: Color(0xFF001E2E),
      ),
      TenturaSwatch(
        container: Color(0xFFE1E0FF),
        onContainer: Color(0xFF16134A),
      ),
      TenturaSwatch(
        container: Color(0xFFF7DCFF),
        onContainer: Color(0xFF2E1A36),
      ),
      TenturaSwatch(
        container: Color(0xFFCDE8E1),
        onContainer: Color(0xFF05201C),
      ),
      TenturaSwatch(
        container: Color(0xFFC9E6FF),
        onContainer: Color(0xFF001E30),
      ),
    ],
    capabilities: TenturaCapabilityColors(
      logistics: TenturaSwatch(
        container: Color(0xFFEEF2FF),
        onContainer: Color(0xFF3730A3),
      ),
      communication: TenturaSwatch(
        container: Color(0xFFECFEFF),
        onContainer: Color(0xFF155E75),
      ),
      knowledge: TenturaSwatch(
        container: Color(0xFFF5F3FF),
        onContainer: Color(0xFF5B21B6),
      ),
      care: TenturaSwatch(
        container: Color(0xFFFDF4FF),
        onContainer: Color(0xFF86198F),
      ),
      resources: TenturaSwatch(
        container: Color(0xFFF0FDFA),
        onContainer: Color(0xFF115E59),
      ),
      technical: TenturaSwatch(
        container: Color(0xFFF5F5F4),
        onContainer: Color(0xFF44403C),
      ),
      rpg: TenturaSwatch(
        container: Color(0xFFFFFBEB),
        onContainer: Color(0xFF78350F),
      ),
      special: TenturaSwatch(
        container: Color(0xFFF1F5F9),
        onContainer: Color(0xFF475569),
      ),
    ),
  );

  // ===========================================================================
  // DARK
  // ===========================================================================

  static const dark = TenturaColorPalette(
    brightness: Brightness.dark,
    brand: Color(0xFF8DCDFF),
    onBrand: Color(0xFF00344F),
    brandContainer: Color(0xFF004B70),
    onBrandContainer: Color(0xFFC9E6FF),
    bg: Color(0xFF0E1216),
    card: Color(0xFF1F262D),
    inset: Color(0xFF27313A),
    insetStrong: Color(0xFF394650),
    frame: Color(0xFF161C22),
    navSurface: Color(0xFF182129),
    navDivider: Color(0xFF394650),
    paneBorder: Color(0xFF303B45),
    divider: Color(0xFF303B45),
    chipInCard: Color(0xFF313D48),
    chipInCardBorder: Color(0xFF3E4C59),
    photoHairline: Color(0x14FFFFFF),
    icon: Color(0xFFC0CBD4),
    outline: Color(0xFF8B9198),
    outlineVariant: Color(0xFF41474D),
    addTagOutline: Color(0xFF8A949E),
    selection: Color(0xFF304B5D),
    onSelection: Color(0xFFD3E5F6),
    attention: Color(0xFFFFB4A0),
    onAttention: Color(0xFF4D1609),
    attentionContainer: Color(0xFF5A2A20),
    onAttentionContainer: Color(0xFFFFDBD1),
    attentionInset: Color(0xFF3D1D17),
    attentionInsetBorder: Color(0xFF7E3F31),
    attentionCounter: Color(0xFF5A2A20),
    onAttentionCounter: Color(0xFFFFDBD1),
    neutralCounter: Color(0xFF29333C),
    onNeutralCounter: Color(0xFFC4CFD9),
    finishedTile: Color(0xFF313D48),
    onFinishedTile: Color(0xFFC0CBD4),
    text: Color(0xFFE0E2E8),
    textMuted: Color(0xFFBBC7D2),
    textFaint: Color(0xFFA7B4C0),
    good: Color(0xFF7DDB9E),
    goodContainer: Color(0xFF00522A),
    onGoodContainer: Color(0xFFB7F1C4),
    warn: Color(0xFFFBBF24),
    warnContainer: Color(0xFF43300C),
    onWarnContainer: Color(0xFFFDE68A),
    danger: Color(0xFFFFB4AB),
    onDanger: Color(0xFF690005),
    dangerContainer: Color(0xFF93000A),
    onDangerContainer: Color(0xFFFFDAD6),
    scrim: Color(0xFF000000),
    chatTints: {
      TenturaChatTint.neutral: (
        base: Color(0xFF131A21),
        pattern: Color(0xFF1E2831),
        swatch: Color(0xFF66727E),
      ),
      TenturaChatTint.sand: (
        base: Color(0xFF1C1913),
        pattern: Color(0xFF2B261C),
        swatch: Color(0xFF94783A),
      ),
      TenturaChatTint.sage: (
        base: Color(0xFF131F18),
        pattern: Color(0xFF1E2E24),
        swatch: Color(0xFF3F8058),
      ),
      TenturaChatTint.rose: (
        base: Color(0xFF1F1617),
        pattern: Color(0xFF2F2223),
        swatch: Color(0xFFA3585C),
      ),
      TenturaChatTint.lilac: (
        base: Color(0xFF1A1722),
        pattern: Color(0xFF282333),
        swatch: Color(0xFF7560AB),
      ),
    },
    avatarHues: [
      TenturaSwatch(
        container: Color(0xFF284777),
        onContainer: Color(0xFFD5E3FF),
      ),
      TenturaSwatch(
        container: Color(0xFF264458),
        onContainer: Color(0xFFC4E7FF),
      ),
      TenturaSwatch(
        container: Color(0xFF3E3D74),
        onContainer: Color(0xFFE1E0FF),
      ),
      TenturaSwatch(
        container: Color(0xFF46324E),
        onContainer: Color(0xFFF2D9F9),
      ),
      TenturaSwatch(
        container: Color(0xFF1F4A43),
        onContainer: Color(0xFFB6EFE4),
      ),
      TenturaSwatch(
        container: Color(0xFF004B70),
        onContainer: Color(0xFFC9E6FF),
      ),
    ],
    capabilities: TenturaCapabilityColors(
      logistics: TenturaSwatch(
        container: Color(0xFF252F4A),
        onContainer: Color(0xFFA5B4FC),
      ),
      communication: TenturaSwatch(
        container: Color(0xFF16323C),
        onContainer: Color(0xFF67E8F9),
      ),
      knowledge: TenturaSwatch(
        container: Color(0xFF2A2647),
        onContainer: Color(0xFFC4B5FD),
      ),
      care: TenturaSwatch(
        container: Color(0xFF3A1F3F),
        onContainer: Color(0xFFF0ABFC),
      ),
      resources: TenturaSwatch(
        container: Color(0xFF123832),
        onContainer: Color(0xFF5EEAD4),
      ),
      technical: TenturaSwatch(
        container: Color(0xFF292524),
        onContainer: Color(0xFFD6D3D1),
      ),
      rpg: TenturaSwatch(
        container: Color(0xFF3B2710),
        onContainer: Color(0xFFFBBF24),
      ),
      special: TenturaSwatch(
        container: Color(0xFF273240),
        onContainer: Color(0xFFCBD5E1),
      ),
    ),
  );

  static TenturaColorPalette of(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;
}

/// Palette for the ambient theme brightness (avatar hues, swatches).
extension TenturaPaletteX on BuildContext {
  TenturaColorPalette get palette =>
      TenturaColorPalette.of(Theme.of(this).colorScheme.brightness);
}
