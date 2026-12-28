import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../tentura_spacing.dart';
import '../tentura_tokens.dart';

/// Where one item of a tree listed from top to bottom stands: its [depth], and
/// for every level down to it whether more of that level follows below.
class TenturaTreePosition {
  const TenturaTreePosition._(this.levelContinues, {required this.firstChild});

  /// Positions of items with [depths], in list order (0 = top level). Past
  /// [maxDepth] an item stands with those at it: the indents of a deep tree
  /// would leave no width for the cards.
  static List<TenturaTreePosition> of(List<int> depths, {int maxDepth = 4}) {
    final levels = [for (final depth in depths) math.min(depth, maxDepth)];
    final result = <TenturaTreePosition>[];
    // From the bottom: whether a level goes on below the item at hand.
    var below = List.filled(maxDepth + 1, false);
    for (var i = levels.length - 1; i >= 0; i--) {
      final depth = levels[i];
      result.add(
        TenturaTreePosition._(
          [for (var level = 1; level <= depth; level++) below[level]],
          firstChild: i > 0 && levels[i - 1] < depth,
        ),
      );
      below = [
        for (var level = 0; level <= maxDepth; level++)
          level == depth || level < depth && below[level],
      ];
    }
    return result.reversed.toList();
  }

  /// From the first level below the top to the item's own.
  final List<bool> levelContinues;

  /// Right under its parent, so that the trunk starts at the parent's edge.
  final bool firstChild;

  int get depth => levelContinues.length;
}

/// An item of a tree of cards, joined to its parent by the lines file managers
/// draw: ├ for a child with more after it, └ for the last one, with trunks of
/// the levels above passing by on the left.
///
/// The gap above the item belongs to it, so that the lines run unbroken from
/// card to card: put the items in a list without separators. The role table
/// has cards and list rows, but nothing that shows how one hangs on another.
class TenturaTreeItem extends StatelessWidget {
  const TenturaTreeItem({
    required this.position,
    required this.gapAbove,
    required this.elbow,
    required this.child,
    super.key,
  });

  final TenturaTreePosition position;
  final double gapAbove;

  /// From the top of [child] to the branch that reaches it.
  final double elbow;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final item = Padding(
      padding: EdgeInsetsDirectional.only(
        start: tt.screenHPadding * position.depth,
        top: gapAbove,
      ),
      child: child,
    );
    if (position.depth == 0) return item;
    return CustomPaint(
      painter: TenturaTreePainter(
        position: position,
        step: tt.screenHPadding,
        elbow: gapAbove + elbow,
        parentRadius: tt.cardRadius,
        color: tt.outline,
        textDirection: Directionality.of(context),
      ),
      child: item,
    );
  }
}

@visibleForTesting
class TenturaTreePainter extends CustomPainter {
  const TenturaTreePainter({
    required this.position,
    required this.step,
    required this.elbow,
    required this.parentRadius,
    required this.color,
    required this.textDirection,
  });

  final TenturaTreePosition position;
  final double step;
  final double elbow;
  final double parentRadius;
  final Color color;
  final TextDirection textDirection;

  /// The trunks from the outermost level in, then the branch to the item.
  List<(Offset, Offset)> lines(Size size) {
    double x(double start) =>
        textDirection == TextDirection.ltr ? start : size.width - start;
    final result = <(Offset, Offset)>[];
    final depth = position.depth;
    for (var level = 1; level <= depth; level++) {
      final own = level == depth;
      final continues = position.levelContinues[level - 1];
      if (!own && !continues) continue;
      final trunk = step * (level - 0.5);
      result.add((
        Offset(x(trunk), own && position.firstChild ? -_corner : 0),
        Offset(x(trunk), continues ? size.height : elbow),
      ));
    }
    result.add((
      Offset(x(step * (depth - 0.5)), elbow),
      Offset(x(step * depth), elbow),
    ));
    return result;
  }

  /// How far the parent's rounded corner rises above its bottom edge where the
  /// trunk leaves it.
  double get _corner {
    final inside = parentRadius - step / 2;
    return inside <= 0
        ? 0
        : parentRadius -
              math.sqrt(parentRadius * parentRadius - inside * inside);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = TenturaSpacing.tight
      ..strokeCap = StrokeCap.butt;
    for (final (from, to) in lines(size)) {
      canvas.drawLine(from, to, paint);
    }
  }

  @override
  bool shouldRepaint(TenturaTreePainter old) =>
      old.position != position ||
      old.step != step ||
      old.elbow != elbow ||
      old.parentRadius != parentRadius ||
      old.color != color ||
      old.textDirection != textDirection;
}
