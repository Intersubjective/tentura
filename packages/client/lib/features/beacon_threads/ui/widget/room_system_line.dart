import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

/// The centered header of an in-chat system message. [TenturaNotice] uses
/// start-aligned copy and does not fit the room timeline's centered anatomy.
/// Callers own outer padding, extra content and any interactive semantics.
class RoomSystemLine extends StatelessWidget {
  const RoomSystemLine({
    required this.text,
    this.icon,
    this.maxLines = 3,
    this.leading,
    this.leadingAvatarTrail,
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

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    final glyph = icon;
    final eventIcon = glyph == null
        ? leading
        : Icon(glyph, size: tt.roomSystemIconSize, color: color);
    final hasLeading = eventIcon != null || leadingAvatarTrail != null;
    return Semantics(
      container: true,
      label: text,
      // Do not announce the visible Text again (#415, #702).
      excludeSemantics: true,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (leadingAvatarTrail case final trail?) ...[
            trail,
            SizedBox(width: tt.iconTextGap / 2),
          ],
          if (eventIcon != null) ...[
            eventIcon,
            SizedBox(width: tt.iconTextGap / 2),
          ],
          Flexible(
            child: Text(
              text,
              textAlign: TextAlign.center,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              style: hasLeading
                  ? TenturaText.roomSystemLabel(color)
                  : TenturaText.bodySmall(tt.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}
