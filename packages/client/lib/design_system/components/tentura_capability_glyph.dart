import 'package:flutter/material.dart';

import 'package:tentura/domain/capability/capability_tag.dart';

import '../tentura_capability_colors.dart';
import '../tentura_radii.dart';
import '../tentura_tokens.dart';

enum _GlyphStyle { square, category, finishedCategory }

/// Square tinted capability glyph: group container with on-container icon.
class TenturaCapabilityGlyph extends StatelessWidget {
  const TenturaCapabilityGlyph({
    required this.tag,
    required this.size,
    super.key,
  }) : _style = _GlyphStyle.square;

  /// Category symbol for a Request identity tile.
  const TenturaCapabilityGlyph.category({
    required this.tag,
    required this.size,
    bool finished = false,
    super.key,
  }) : _style = finished ? _GlyphStyle.finishedCategory : _GlyphStyle.category;

  final CapabilityTag tag;
  final double size;
  final _GlyphStyle _style;

  @override
  Widget build(BuildContext context) {
    final swatch = context.capabilityColors.swatchFor(tag.group);
    final finishedTokens = _style == _GlyphStyle.finishedCategory
        ? context.tt
        : null;
    final fill = finishedTokens?.finishedTile ?? swatch.container;
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: _style == _GlyphStyle.square
            ? BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(size * 0.2),
              )
            : ShapeDecoration(color: fill, shape: TenturaRadii.categoryTile),
        child: Center(
          child: Icon(
            tag.icon,
            size: size * 0.52,
            color: finishedTokens?.onFinishedTile ?? swatch.onContainer,
          ),
        ),
      ),
    );
  }
}
