import 'package:flutter/material.dart';

/// Container, on-container text and accent for one person-tag colour.
@immutable
class TenturaTagSwatch {
  const TenturaTagSwatch({
    required this.container,
    required this.onContainer,
    required this.accent,
  });

  final Color container;
  final Color onContainer;

  /// Non-text mark on [container] (glyph circle); keeps ≥ 3:1 against it.
  final Color accent;

  TenturaTagSwatch lerpTo(TenturaTagSwatch other, double t) => TenturaTagSwatch(
    container: Color.lerp(container, other.container, t)!,
    onContainer: Color.lerp(onContainer, other.onContainer, t)!,
    accent: Color.lerp(accent, other.accent, t)!,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TenturaTagSwatch &&
          container == other.container &&
          onContainer == other.onContainer &&
          accent == other.accent;

  @override
  int get hashCode => Object.hash(container, onContainer, accent);
}

/// Person-tag colour palette (colour index 0–7) as a [ThemeExtension].
class TenturaTagColors extends ThemeExtension<TenturaTagColors> {
  const TenturaTagColors({required this.swatches});

  static const swatchCount = 8;

  final List<TenturaTagSwatch> swatches;

  // Stored indices in both themes: 0 rose, 1 amber-brown, 2 gold, 3 green,
  // 4 teal, 5 blue, 6 violet, 7 pink. Keep this order for existing tags.
  // Material HCT tones (container, text, accent): 90/20/40 and 30/90/80.
  static const light = TenturaTagColors(
    swatches: [
      TenturaTagSwatch(
        container: Color(0xFFFFD8EB),
        onContainer: Color(0xFF571543),
        accent: Color(0xFF8F4474),
      ),
      TenturaTagSwatch(
        container: Color(0xFFFFDEA7),
        onContainer: Color(0xFF412D00),
        accent: Color(0xFF7C5800),
      ),
      TenturaTagSwatch(
        container: Color(0xFFF9E27F),
        onContainer: Color(0xFF393000),
        accent: Color(0xFF6E5E01),
      ),
      TenturaTagSwatch(
        container: Color(0xFFB8F1B5),
        onContainer: Color(0xFF023910),
        accent: Color(0xFF37693A),
      ),
      TenturaTagSwatch(
        container: Color(0xFFA1F1E5),
        onContainer: Color(0xFF003732),
        accent: Color(0xFF066A61),
      ),
      TenturaTagSwatch(
        container: Color(0xFFCFE5FF),
        onContainer: Color(0xFF003355),
        accent: Color(0xFF256293),
      ),
      TenturaTagSwatch(
        container: Color(0xFFE6DEFF),
        onContainer: Color(0xFF322569),
        accent: Color(0xFF60549B),
      ),
      TenturaTagSwatch(
        container: Color(0xFFFFD6FD),
        onContainer: Color(0xFF4C1C53),
        accent: Color(0xFF7F4B84),
      ),
    ],
  );

  static const dark = TenturaTagColors(
    swatches: [
      TenturaTagSwatch(
        container: Color(0xFF732D5B),
        onContainer: Color(0xFFFFD8EB),
        accent: Color(0xFFFFAEDC),
      ),
      TenturaTagSwatch(
        container: Color(0xFF5E4200),
        onContainer: Color(0xFFFFDEA7),
        accent: Color(0xFFF3BE58),
      ),
      TenturaTagSwatch(
        container: Color(0xFF534600),
        onContainer: Color(0xFFF9E27F),
        accent: Color(0xFFDCC667),
      ),
      TenturaTagSwatch(
        container: Color(0xFF1E5125),
        onContainer: Color(0xFFB8F1B5),
        accent: Color(0xFF9DD49B),
      ),
      TenturaTagSwatch(
        container: Color(0xFF005049),
        onContainer: Color(0xFFA1F1E5),
        accent: Color(0xFF85D5C9),
      ),
      TenturaTagSwatch(
        container: Color(0xFF004A78),
        onContainer: Color(0xFFCFE5FF),
        accent: Color(0xFF99CBFF),
      ),
      TenturaTagSwatch(
        container: Color(0xFF483C81),
        onContainer: Color(0xFFE6DEFF),
        accent: Color(0xFFCABEFF),
      ),
      TenturaTagSwatch(
        container: Color(0xFF65336B),
        onContainer: Color(0xFFFFD6FD),
        accent: Color(0xFFF0B1F3),
      ),
    ],
  );

  /// Swatch for a stored colour index; out-of-range indexes wrap.
  TenturaTagSwatch swatchFor(int colorIndex) =>
      swatches[colorIndex % swatchCount];

  @override
  TenturaTagColors copyWith({List<TenturaTagSwatch>? swatches}) =>
      TenturaTagColors(swatches: swatches ?? this.swatches);

  @override
  TenturaTagColors lerp(ThemeExtension<TenturaTagColors>? other, double t) {
    if (other is! TenturaTagColors) return this;
    if (t <= 0) return this;
    if (t >= 1) return other;
    return TenturaTagColors(
      swatches: [
        for (var i = 0; i < swatchCount; i++)
          swatches[i].lerpTo(other.swatches[i], t),
      ],
    );
  }
}

extension TenturaTagColorsX on BuildContext {
  /// Fail-fast access; callers must sit under `TenturaTheme`.
  TenturaTagColors get tagColors =>
      Theme.of(this).extension<TenturaTagColors>()!;
}
