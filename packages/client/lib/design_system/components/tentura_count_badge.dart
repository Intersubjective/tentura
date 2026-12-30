import 'package:flutter/material.dart';

import '../tentura_radii.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';

enum _CountBadgeTone { neutral, attention, unread }

/// Tabular count for a collection, decisions awaiting the viewer, or unread activity.
class TenturaCountBadge extends StatelessWidget {
  const TenturaCountBadge.neutral({required this.count, this.text, super.key})
    : _tone = _CountBadgeTone.neutral;

  const TenturaCountBadge.attention({required this.count, super.key})
    : _tone = _CountBadgeTone.attention,
      text = null;

  const TenturaCountBadge.unread({required this.count, this.text, super.key})
    : _tone = _CountBadgeTone.unread;

  final int count;

  /// Optional localized copy for a count with a qualifier.
  final String? text;
  final _CountBadgeTone _tone;

  /// Counts above this read as `99+`.
  static const int maxShown = 99;

  /// The text the chip shows for [count].
  static String label(int count) => count > maxShown ? '$maxShown+' : '$count';

  static TextStyle _labelStyle(Color color) =>
      TenturaText.withTabular(TenturaText.labelMedium(color));

  /// The width the chip takes for [count] in [context] (text scale and
  /// direction included), for layouts that size around it before building.
  static double widthFor(BuildContext context, int count) {
    final tt = context.tt;
    final painter = TextPainter(
      text: TextSpan(
        text: label(count),
        style: _labelStyle(tt.onNeutralCounter),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width + 2 * tt.counterPillHPadding;
    painter.dispose();
    return width < tt.counterPillMinWidth ? tt.counterPillMinWidth : width;
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final scheme = Theme.of(context).colorScheme;
    final (fill, ink) = switch (_tone) {
      _CountBadgeTone.neutral => (tt.neutralCounter, tt.onNeutralCounter),
      _CountBadgeTone.attention => (tt.attentionCounter, tt.onAttentionCounter),
      _CountBadgeTone.unread => (scheme.primary, scheme.onPrimary),
    };
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: tt.counterPillMinWidth,
        minHeight: tt.counterPillHeight,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(TenturaRadii.pill),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: tt.counterPillHPadding),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              text ?? label(count),
              // Qualified copy shares a line with bodySmall metadata. Match
              // its font metrics even when the enclosing Wrap changes runs.
              style: text == null
                  ? _labelStyle(ink)
                  : TenturaText.withTabular(TenturaText.labelLarge(ink)),
            ),
          ),
        ),
      ),
    );
  }
}
