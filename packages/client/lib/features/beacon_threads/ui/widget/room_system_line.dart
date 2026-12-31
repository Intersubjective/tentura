import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

/// The centered header of an in-chat system message. [TenturaNotice] uses
/// start-aligned copy and does not fit the room timeline's centered anatomy.
/// Callers own outer padding and any interactive semantics for [below].
class RoomSystemLine extends StatelessWidget {
  const RoomSystemLine({
    required this.text,
    this.icon,
    this.maxLines = 3,
    this.leading,
    this.leadingAvatarTrail,
    this.below,
    super.key,
  }) : assert(
         icon == null || leading == null,
         'Supply an icon or a custom leading glyph, not both.',
       );

  final String text;
  final IconData? icon;
  final int maxLines;

  /// An alternative to [icon], for compound timeline event glyphs.
  final Widget? leading;
  final Widget? leadingAvatarTrail;

  /// Related content inside the same card, with its own semantics.
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    final glyph = icon;
    final eventIcon = glyph == null
        ? leading
        : Icon(glyph, size: tt.roomSystemIconSize, color: color);
    final label = Text(
      text,
      textAlign: TextAlign.center,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: TenturaText.bodySmall(tt.textMuted),
    );
    final trail = leadingAvatarTrail;
    final line = Semantics(
      container: true,
      label: text,
      // Do not announce the visible Text again (#415, #702).
      excludeSemantics: true,
      child: trail == null && eventIcon == null
          ? label
          : OverflowBar(
              spacing: tt.iconTextGap / 2,
              overflowSpacing: tt.tightGap,
              overflowAlignment: OverflowBarAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: tt.iconTextGap / 2,
                  children: [?trail, ?eventIcon],
                ),
                label,
              ],
            ),
    );
    final detail = below;
    return Align(
      heightFactor: 1,
      child: TenturaTechCardStatic(
        padding: EdgeInsets.symmetric(
          horizontal: tt.iconTextGap,
          vertical: tt.tightGap,
        ),
        child: detail == null
            ? line
            : Column(
                mainAxisSize: MainAxisSize.min,
                spacing: tt.tightGap,
                children: [line, detail],
              ),
      ),
    );
  }
}
