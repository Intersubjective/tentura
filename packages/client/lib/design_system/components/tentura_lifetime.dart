import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_post_lifetime.dart';

import '../tentura_radii.dart';
import '../tentura_spacing.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';

/// One snapshot of the countdown, formatted by `PostLifetimeTicker`.
final class PostLifetimeState {
  const PostLifetimeState({
    required Duration this.remaining,
    required this.label,
    required this.warn,
  });

  const PostLifetimeState.inactive({required this.label})
    : remaining = null,
      warn = false;

  final Duration? remaining;
  final String label;
  final bool warn;

  Color _foreground(TenturaTokens tokens) =>
      warn ? tokens.warn : tokens.textMuted;
}

/// Displays the ticker's label and warning tone with an hourglass. A plain
/// `TenturaMetaText` has no icon, pill surface, or warning treatment.
class TenturaLifetimePill extends StatelessWidget {
  const TenturaLifetimePill({required this.state, super.key});

  static const glyph = Icons.hourglass_empty;

  final PostLifetimeState state;

  @override
  Widget build(BuildContext context) {
    if (state.label.isEmpty) return const SizedBox.shrink();
    final tt = context.tt;
    final foreground = state._foreground(tt);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tt.inset,
        borderRadius: BorderRadius.circular(TenturaRadii.pill),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: tt.iconTextGap,
          vertical: tt.tightGap,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (state.remaining != null) ...[
              Icon(glyph, size: tt.iconSize, color: foreground),
              SizedBox(width: tt.iconTextGap),
            ],
            Flexible(
              child: Text(state.label, style: TenturaText.status(foreground)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Adapts the Material linear progress indicator to the same lifetime snapshot
/// and tone as [TenturaLifetimePill].
class TenturaLifetimeBar extends StatelessWidget {
  const TenturaLifetimeBar({
    required this.state,
    this.totalHours = BeaconPostLifetime.maxHours,
    super.key,
  }) : assert(totalHours > 0, 'A lifetime bar must have a positive total');

  final PostLifetimeState state;
  final int totalHours;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final remaining = state.remaining ?? Duration.zero;
    final total = Duration(hours: totalHours);
    final fraction = remaining.inMicroseconds / total.inMicroseconds;
    return LinearProgressIndicator(
      value: fraction.clamp(0.0, 1.0),
      minHeight: TenturaSpacing.lifetimeBarHeight,
      backgroundColor: tt.inset,
      color: state._foreground(tt),
      borderRadius: BorderRadius.circular(TenturaRadii.pill),
    );
  }
}
