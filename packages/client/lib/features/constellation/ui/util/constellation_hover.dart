import 'package:flutter/gestures.dart';

/// A touch event can arrive as hover on web, but must not change Field hover.
bool isConstellationHoverPointer(PointerDeviceKind kind) =>
    kind == PointerDeviceKind.mouse || kind == PointerDeviceKind.stylus;
