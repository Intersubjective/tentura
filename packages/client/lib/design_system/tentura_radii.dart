import 'dart:math' as math;

import 'package:flutter/painting.dart';

/// Border radii for the Tentura operational (dense list) UI.
abstract final class TenturaRadii {
  static const double card = 24;
  static const double pane = 28;
  static const double inset = 16;
  static const double railFab = 16;
  static const double thumbnail = 12;
  static const double photoInner = 4;
  static const double filterChip = 8;
  static const double tag = 8;
  static const double pill = 999;
  static const double button = pill;
  static const double cardDense = inset;

  static const ShapeBorder categoryTile = _CategoryTileShape();
  static const tabIndicator = BorderRadius.vertical(top: Radius.circular(1.5));

  /// Half the height of the stadium search field.
  static const double searchBar = 24;

  /// Reply quote/banner accent bar corners (≤ 4dp per design-system rule).
  static const double accentBar = 4;
  static const double avatar = 999;
}

/// A borderless eight-lobed outline that scales with the category tile.
class _CategoryTileShape extends ShapeBorder {
  const _CategoryTileShape();

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    const lobes = 8;
    const samples = lobes * 12;
    final center = rect.center;
    final radius = rect.shortestSide / 2;
    final points = [
      for (var i = 0; i < samples; i++)
        center + _scallopPoint(2 * math.pi * i / samples, radius, lobes),
    ];
    return Path()..addPolygon(points, true);
  }

  Offset _scallopPoint(double angle, double radius, int lobes) {
    final distance = radius * (0.92 + 0.08 * math.cos(lobes * angle));
    return Offset(math.cos(angle) * distance, math.sin(angle) * distance);
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => this;
}
