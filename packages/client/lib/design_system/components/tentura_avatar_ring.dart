import 'package:flutter/material.dart';

/// Paints a non-interactive ring over an avatar or map node without
/// changing the child's size. This promotes the avatar's self halo; unlike
/// `TenturaFocusRing`, it marks node state, not keyboard focus.
class TenturaAvatarRing extends StatelessWidget {
  const TenturaAvatarRing({
    required this.size,
    required this.color,
    required this.strokeWidth,
    required this.child,
    this.inset = 0,
    this.roundedSquare = false,
    super.key,
  });

  final double size;
  final Color color;
  final double strokeWidth;

  /// Distance from the node edge to the outer edge of the stroke.
  final double inset;
  final bool roundedSquare;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(child: child),
          IgnorePointer(
            child: CustomPaint(
              painter: _AvatarRingPainter(
                color: color,
                strokeWidth: strokeWidth,
                inset: inset,
                roundedSquare: roundedSquare,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AvatarRingPainter extends CustomPainter {
  _AvatarRingPainter({
    required this.color,
    required this.strokeWidth,
    required this.inset,
    required this.roundedSquare,
  });

  final Color color;
  final double strokeWidth;
  final double inset;
  final bool roundedSquare;

  @override
  void paint(Canvas canvas, Size size) {
    final strokeCenterInset = inset + strokeWidth / 2;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..isAntiAlias = true;
    if (roundedSquare) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(strokeCenterInset),
          Radius.circular(size.shortestSide * 0.2),
        ),
        paint,
      );
    } else {
      canvas.drawCircle(
        size.center(Offset.zero),
        size.shortestSide / 2 - strokeCenterInset,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _AvatarRingPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.inset != inset ||
      oldDelegate.roundedSquare != roundedSquare;
}
