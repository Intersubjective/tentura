import 'dart:math' as math;

import 'package:flutter/painting.dart';

/// Convert opaque sRGB to CIELAB using the sRGB D65 reference white.
(double, double, double) labFromSrgb(Color color) {
  double linearize(double c) =>
      c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  double labCurve(double t) => t > 216 / 24389
      ? math.pow(t, 1 / 3).toDouble()
      : (24389 / 27 * t + 16) / 116;

  final r = linearize(color.r);
  final g = linearize(color.g);
  final b = linearize(color.b);
  final x = labCurve((0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / 0.95047);
  final y = labCurve(color.computeLuminance());
  final z = labCurve((0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / 1.08883);
  return (116 * y - 16, 500 * (x - y), 200 * (y - z));
}

/// CIEDE2000 with standard viewing weights kL = kC = kH = 1.
/// See Sharma, Wu and Dalal (2005), doi:10.1002/col.20070.
double ciede2000(
  (double, double, double) left,
  (double, double, double) right,
) {
  final (l1, a1, b1) = left;
  final (l2, a2, b2) = right;
  double square(double x) => x * x;
  double chroma(double a, double b) => math.sqrt(square(a) + square(b));
  double chromaWeight(double c) {
    final power = math.pow(c, 7);
    return math.sqrt(power / (power + math.pow(25, 7)));
  }

  double radians(double degrees) => degrees * math.pi / 180;
  double cosDegrees(double degrees) => math.cos(radians(degrees));
  double hue(double a, double b) => (math.atan2(b, a) * 180 / math.pi) % 360;

  final g = 0.5 * (1 - chromaWeight((chroma(a1, b1) + chroma(a2, b2)) / 2));
  final p1 = a1 * (1 + g);
  final p2 = a2 * (1 + g);
  final c1 = chroma(p1, b1);
  final c2 = chroma(p2, b2);
  final h1 = hue(p1, b1);
  final h2 = hue(p2, b2);
  final difference = h2 - h1;
  final achromatic = c1 * c2 == 0;
  final dHue = achromatic
      ? 0.0
      : difference.abs() <= 180
      ? difference
      : difference - (difference > 180 ? 360 : -360);
  final meanHue = achromatic
      ? h1 + h2
      : ((h1 + h2) / 2 + (difference.abs() > 180 ? 180 : 0)) % 360;

  final dL = l2 - l1;
  final dC = c2 - c1;
  final dH = 2 * math.sqrt(c1 * c2) * math.sin(radians(dHue / 2));
  final meanL = (l1 + l2) / 2;
  final meanC = (c1 + c2) / 2;
  final t =
      1 -
      0.17 * cosDegrees(meanHue - 30) +
      0.24 * cosDegrees(2 * meanHue) +
      0.32 * cosDegrees(3 * meanHue + 6) -
      0.20 * cosDegrees(4 * meanHue - 63);
  final lightnessOffset = square(meanL - 50);
  final sL = 1 + 0.015 * lightnessOffset / math.sqrt(20 + lightnessOffset);
  final sC = 1 + 0.045 * meanC;
  final sH = 1 + 0.015 * meanC * t;
  final rotation = 30 * math.exp(-square((meanHue - 275) / 25));
  final rT = -2 * chromaWeight(meanC) * math.sin(radians(2 * rotation));
  return math.sqrt(
    square(dL / sL) +
        square(dC / sC) +
        square(dH / sH) +
        rT * dC / sC * dH / sH,
  );
}
