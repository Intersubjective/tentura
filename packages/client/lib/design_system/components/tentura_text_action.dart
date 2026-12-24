import 'package:flutter/material.dart';

import '../tentura_text.dart';
import '../tentura_tokens.dart';
import '../tentura_tone.dart';
import 'tentura_status_text.dart';

/// Inline text action with optional leading icon; 48 dp minimum tap target.
class TenturaTextAction extends StatelessWidget {
  const TenturaTextAction({
    required this.label,
    super.key,
    this.onPressed,
    this.tone = TenturaTone.info,
    this.icon,
    this.semanticsIdentifier,
    this.semanticsLabel,
    this.flushStart = false,
    this.flushEnd = false,
    this.minInteractive = false,
    this.inActionRow = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final TenturaTone tone;
  final Widget? icon;
  final String? semanticsIdentifier;

  /// A more descriptive spoken name when the visible label is abbreviated.
  final String? semanticsLabel;

  /// Zero start padding so the label aligns with body text above it.
  final bool flushStart;

  /// Zero end padding, for a long label in a narrow column.
  final bool flushEnd;

  /// When true, uses [kMinInteractiveDimension] (48) instead of the dense 44
  /// visual minimum. The padded touch target is at least 48 either way.
  final bool minInteractive;

  /// Laid out beside theme buttons in a wrapping action row (a card footer):
  /// the visual minimum is the theme button height, so the row's buttons
  /// share one height (the padded tap target stays 48), and a long label
  /// wraps onto more lines instead of being cut.
  final bool inActionRow;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    // A disabled action must look disabled (#258): the label's own style
    // fixes its colour, so TextButton's disabled foreground never reached it.
    final color = onPressed == null ? tt.textFaint : tenturaToneColor(tt, tone);
    final minSide = minInteractive
        ? kMinInteractiveDimension
        : inActionRow
        ? tt.buttonHeight
        : 44.0;
    final maxLines = inActionRow ? null : 1;
    final overflow = inActionRow ? null : TextOverflow.ellipsis;
    final button = TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        padding: EdgeInsetsDirectional.fromSTEB(
          flushStart ? 0 : 12,
          10,
          flushEnd ? 0 : 12,
          10,
        ),
        minimumSize: Size(minSide, minSide),
        tapTargetSize: MaterialTapTargetSize.padded,
        foregroundColor: color,
        disabledForegroundColor: color,
        alignment: flushStart
            ? AlignmentDirectional.centerStart
            : Alignment.center,
      ),
      child: icon == null
          ? Text(
              label,
              semanticsLabel: semanticsLabel,
              style: TenturaText.command(color),
              maxLines: maxLines,
              overflow: overflow,
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconTheme(
                  data: IconThemeData(size: 14, color: color),
                  child: icon!,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    semanticsLabel: semanticsLabel,
                    style: TenturaText.command(color),
                    maxLines: maxLines,
                    overflow: overflow,
                  ),
                ),
              ],
            ),
    );
    final identifier = semanticsIdentifier;
    return identifier == null
        ? button
        : Semantics(
            identifier: identifier,
            button: true,
            enabled: onPressed != null,
            child: button,
          );
  }
}
