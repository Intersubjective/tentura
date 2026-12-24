import 'package:flutter/material.dart';

import '../tentura_radii.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';

/// Tabular count for a collection or for decisions awaiting the viewer.
class TenturaCountBadge extends StatelessWidget {
  const TenturaCountBadge.neutral({required this.count, this.text, super.key})
    : _attention = false;

  const TenturaCountBadge.attention({required this.count, super.key})
    : _attention = true,
      text = null;

  final int count;

  /// Optional localized copy for a neutral count with a qualifier.
  final String? text;
  final bool _attention;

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
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: tt.counterPillMinWidth,
        minHeight: tt.counterPillHeight,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: _attention ? tt.attentionCounter : tt.neutralCounter,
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
                  ? _labelStyle(
                      _attention ? tt.onAttentionCounter : tt.onNeutralCounter,
                    )
                  : TenturaText.withTabular(
                      TenturaText.labelLarge(tt.onNeutralCounter),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
