import 'dart:ui' show Brightness;

import 'package:flutter/painting.dart';

/// Shared elevation treatments for Tentura surfaces.
abstract final class TenturaShadows {
  static final _light = List<BoxShadow>.unmodifiable([
    BoxShadow(
      color: const Color(0xFF000000).withValues(alpha: 0.12),
      offset: const Offset(0, 2),
      blurRadius: 8,
    ),
  ]);
  static final _dark = List<BoxShadow>.unmodifiable([
    BoxShadow(
      color: const Color(0xFF000000).withValues(alpha: 0.32),
      offset: const Offset(0, 2),
      blurRadius: 8,
    ),
    BoxShadow(
      color: const Color(0xFFFFFFFF).withValues(alpha: 0.08),
      spreadRadius: 1,
    ),
  ]);

  /// A small shadow for controls above content, with an edge in dark themes.
  static List<BoxShadow> floating(Brightness brightness) =>
      brightness == Brightness.dark ? _dark : _light;
}
