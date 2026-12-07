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

  static const tabIndicator = BorderRadius.vertical(top: Radius.circular(1.5));

  /// Half the height of the stadium search field.
  static const double searchBar = 24;

  /// Reply quote/banner accent bar corners (≤ 4dp per design-system rule).
  static const double accentBar = 4;
  static const double avatar = 999;
}
