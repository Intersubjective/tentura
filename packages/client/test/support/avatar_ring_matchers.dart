import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder avatarRingsIn(Finder owner) => find.descendant(
  of: owner,
  // Match the public component without requiring its library to exist yet.
  matching: find.byWidgetPredicate(
    (widget) => widget.runtimeType.toString() == 'TenturaAvatarRing',
    description: 'TenturaAvatarRing',
  ),
);

Matcher paintsCircularAvatarRing(
  Size size, {
  required Color color,
  required double stroke,
  required double inset,
}) =>
    (paints..something(
          (method, args) =>
              method == #drawCircle &&
              args[0] == size.center(Offset.zero) &&
              args[1] == size.shortestSide / 2 - inset - stroke / 2 &&
              _isStroke(args[2] as Paint, color, stroke),
        ))
        as Matcher;

Matcher paintsRoundedSquareAvatarRing(
  Size size, {
  required Color color,
  required double stroke,
  required double inset,
  required double cornerRadius,
}) =>
    (paints..something(
          (method, args) =>
              method == #drawRRect &&
              args[0] ==
                  RRect.fromRectAndRadius(
                    (Offset.zero & size).deflate(inset + stroke / 2),
                    Radius.circular(cornerRadius),
                  ) &&
              _isStroke(args[1] as Paint, color, stroke),
        ))
        as Matcher;

bool _isStroke(Paint paint, Color color, double width) =>
    paint.style == PaintingStyle.stroke &&
    paint.color.toARGB32() == color.toARGB32() &&
    paint.strokeWidth == width;
