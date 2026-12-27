import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../tentura_colors.dart';

/// Drawings over the chat colour. The artwork is Tentura's own, drawn in code.
enum TenturaChatPattern { none, doodles, dots, waves }

/// What a person chose for the area behind chat bubbles.
typedef TenturaChatBackgroundStyle = ({
  TenturaChatTint tint,
  TenturaChatPattern pattern,
});

const kTenturaChatBackgroundDefault = (
  tint: TenturaChatTint.neutral,
  pattern: TenturaChatPattern.doodles,
);

/// The viewer's chosen background for every [TenturaChatBackground] below.
class TenturaChatBackgroundScope extends InheritedWidget {
  const TenturaChatBackgroundScope({
    required this.style,
    required super.child,
    super.key,
  });

  final TenturaChatBackgroundStyle style;

  static TenturaChatBackgroundStyle of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<TenturaChatBackgroundScope>()
          ?.style ??
      kTenturaChatBackgroundDefault;

  @override
  bool updateShouldNotify(TenturaChatBackgroundScope oldWidget) =>
      oldWidget.style != style;
}

/// Colour and pattern behind chat bubbles; fills the space [child] is given.
class TenturaChatBackground extends StatelessWidget {
  const TenturaChatBackground({required this.child, this.style, super.key})
    : sample = false;

  /// A picker's thumbnail of [style]'s pattern: smaller figures in a clear
  /// ink, since the real one is meant to be overlooked.
  const TenturaChatBackground.sample({
    required TenturaChatBackgroundStyle this.style,
    required this.child,
    super.key,
  }) : sample = true;

  final Widget child;

  /// Shows this style instead of the chosen one (preview, option tiles).
  final TenturaChatBackgroundStyle? style;

  final bool sample;

  @override
  Widget build(BuildContext context) {
    final (:tint, :pattern) = style ?? TenturaChatBackgroundScope.of(context);
    final colors = context.palette.chatTints[tint]!;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          // Scrolling messages do not repaint it.
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _ChatBackgroundPainter(
                base: colors.base,
                ink: sample ? context.palette.textMuted : colors.pattern,
                tileSize: sample ? _sampleTileSize : _tileSize,
                pattern: pattern,
                pixelRatio: MediaQuery.devicePixelRatioOf(context),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _ChatBackgroundPainter extends CustomPainter {
  const _ChatBackgroundPainter({
    required this.base,
    required this.ink,
    required this.tileSize,
    required this.pattern,
    required this.pixelRatio,
  });

  final Color base;
  final Color ink;
  final double tileSize;
  final TenturaChatPattern pattern;
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    canvas.drawRect(area, Paint()..color = base);
    if (pattern == TenturaChatPattern.none) return;
    final tile = _patternTile(pattern, pixelRatio);
    final scale = tileSize / tile.width;
    canvas.drawRect(
      area,
      Paint()
        ..shader = ImageShader(
          tile,
          TileMode.repeated,
          TileMode.repeated,
          Matrix4.diagonal3Values(scale, scale, 1).storage,
          filterQuality: FilterQuality.low,
        )
        ..colorFilter = ColorFilter.mode(ink, BlendMode.srcIn),
    );
  }

  @override
  bool shouldRepaint(_ChatBackgroundPainter oldDelegate) =>
      oldDelegate.base != base ||
      oldDelegate.ink != ink ||
      oldDelegate.tileSize != tileSize ||
      oldDelegate.pattern != pattern ||
      oldDelegate.pixelRatio != pixelRatio;
}

const _tileSize = 168.0;
const _sampleTileSize = _tileSize * 2 / 3;
const _strokeWidth = 1.6;

/// One image per pattern and screen density: a frame draws a single textured
/// rectangle, however many figures it shows.
final _patternTiles = <(TenturaChatPattern, double), ui.Image>{};

ui.Image _patternTile(TenturaChatPattern pattern, double pixelRatio) =>
    _patternTiles.putIfAbsent((pattern, pixelRatio), () {
      final side = math.max(1, (_tileSize * pixelRatio).round());
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..scale(side / _tileSize);
      final ink = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      switch (pattern) {
        case TenturaChatPattern.none:
          break;
        case TenturaChatPattern.doodles:
          _paintDoodles(canvas, ink);
        case TenturaChatPattern.dots:
          _paintDots(canvas);
        case TenturaChatPattern.waves:
          _paintWaves(canvas, ink);
      }
      final picture = recorder.endRecording();
      final image = picture.toImageSync(side, side);
      picture.dispose();
      return image;
    });

void _paintDots(Canvas canvas) {
  const step = _tileSize / 7;
  final dot = Paint();
  for (var row = 0; row < 7; row++) {
    for (var column = 0; column < 7; column++) {
      canvas.drawCircle(
        Offset((column + 0.5) * step, (row + 0.5) * step),
        _strokeWidth,
        dot,
      );
    }
  }
}

void _paintWaves(Canvas canvas, Paint ink) {
  const rows = 6;
  const halfWave = _tileSize / 6;
  const rowHeight = _tileSize / rows;
  for (var row = 0; row < rows; row++) {
    // Starts outside the tile, so the seam has no round cap.
    final wave = Path()..moveTo(-halfWave * 2, (row + 0.5) * rowHeight);
    for (var half = 0; half < 10; half++) {
      wave.relativeQuadraticBezierTo(
        halfWave / 2,
        half.isEven ? -rowHeight / 2 : rowHeight / 2,
        halfWave,
        0,
      );
    }
    canvas.drawPath(wave, ink);
  }
}

/// Small figures of asking and helping, each in a box about 28 wide around
/// its centre and clear of the tile's edges.
void _paintDoodles(Canvas canvas, Paint ink) {
  void figure(double x, double y, double turn, Path path) {
    canvas
      ..save()
      ..translate(x, y)
      ..rotate(turn)
      ..drawPath(path, ink)
      ..restore();
  }

  void sparkle(double x, double y) => figure(
    x,
    y,
    0,
    Path()
      ..moveTo(0, -4)
      ..lineTo(0, 4)
      ..moveTo(-4, 0)
      ..lineTo(4, 0),
  );

  // Tent.
  figure(
    26,
    28,
    -0.12,
    Path()
      ..moveTo(-14, 11)
      ..lineTo(0, -11)
      ..lineTo(14, 11)
      ..close()
      ..moveTo(-5, 11)
      ..lineTo(0, 0)
      ..lineTo(5, 11)
      ..moveTo(0, -11)
      ..lineTo(0, -15),
  );
  // Speech bubble.
  figure(
    82,
    24,
    0.14,
    Path()
      ..addRRect(
        RRect.fromLTRBR(-14, -11, 14, 7, const Radius.circular(7)),
      )
      ..moveTo(-6, 7)
      ..lineTo(-8, 13)
      ..lineTo(1, 7)
      ..moveTo(-6, -2)
      ..lineTo(6, -2),
  );
  // Leaf.
  figure(
    138,
    32,
    0.6,
    Path()
      ..moveTo(0, 15)
      ..lineTo(0, -5)
      ..moveTo(0, 10)
      ..quadraticBezierTo(-13, 2, 0, -14)
      ..quadraticBezierTo(13, 2, 0, 10),
  );
  // Cup.
  figure(
    34,
    88,
    0.1,
    Path()
      ..moveTo(-11, -6)
      ..lineTo(-9, 8)
      ..quadraticBezierTo(-8, 11, -5, 11)
      ..lineTo(3, 11)
      ..quadraticBezierTo(6, 11, 7, 8)
      ..lineTo(9, -6)
      ..close()
      ..moveTo(8, -2)
      ..quadraticBezierTo(16, -2, 14, 3)
      ..quadraticBezierTo(13, 6, 8, 5)
      ..moveTo(-4, -10)
      ..quadraticBezierTo(-6, -13, -4, -15)
      ..moveTo(2, -10)
      ..quadraticBezierTo(0, -13, 2, -15),
  );
  // Three people, connected.
  figure(
    92,
    82,
    -0.2,
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(0, -9), radius: 4))
      ..addOval(Rect.fromCircle(center: const Offset(-11, 8), radius: 4))
      ..addOval(Rect.fromCircle(center: const Offset(11, 8), radius: 4))
      ..moveTo(-2.5, -5.5)
      ..lineTo(-8.5, 4.5)
      ..moveTo(2.5, -5.5)
      ..lineTo(8.5, 4.5)
      ..moveTo(-7, 8)
      ..lineTo(7, 8),
  );
  // Key.
  figure(
    142,
    92,
    -0.7,
    Path()
      ..addOval(Rect.fromCircle(center: const Offset(-9, 0), radius: 5.5))
      ..moveTo(-3.5, 0)
      ..lineTo(14, 0)
      ..lineTo(14, 5)
      ..moveTo(8, 0)
      ..lineTo(8, 4),
  );
  // Heart.
  figure(
    26,
    142,
    -0.2,
    Path()
      ..moveTo(0, 10)
      ..cubicTo(-18, -2, -9, -14, 0, -5)
      ..cubicTo(9, -14, 18, -2, 0, 10),
  );
  // Letter.
  figure(
    84,
    140,
    0.12,
    Path()
      ..addRRect(
        RRect.fromLTRBR(-14, -9, 14, 9, const Radius.circular(3)),
      )
      ..moveTo(-12, -7)
      ..lineTo(0, 2)
      ..lineTo(12, -7),
  );
  // Sun.
  final sun = Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 6));
  for (var ray = 0; ray < 8; ray++) {
    final direction = Offset.fromDirection(ray * math.pi / 4);
    final from = direction * 9.5;
    final to = direction * 13;
    sun
      ..moveTo(from.dx, from.dy)
      ..lineTo(to.dx, to.dy);
  }
  figure(140, 144, 0.2, sun);

  sparkle(54, 56);
  sparkle(112, 54);
  sparkle(62, 114);
  sparkle(116, 116);
  sparkle(164 - 4, 62);
  sparkle(8, 62);
}
