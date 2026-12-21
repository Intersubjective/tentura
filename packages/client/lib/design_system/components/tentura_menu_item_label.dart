import 'package:flutter/material.dart';

import '../tentura_text.dart';
import '../tentura_tokens.dart';

/// Icon and text for a popup menu item, with an optional destructive tone.
/// TenturaMenuTile is a full navigation control with its own interaction.
class TenturaMenuItemLabel extends StatelessWidget {
  const TenturaMenuItemLabel({
    required this.icon,
    required this.label,
    this.subtitle,
    this.destructive = false,
    super.key,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tt = context.tt;
    final fg = destructive ? scheme.error : scheme.onSurface;
    return Row(
      children: [
        Icon(
          icon,
          size: tt.iconSize,
          color: destructive ? fg : scheme.onSurfaceVariant,
        ),
        SizedBox(width: tt.avatarTextGap),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TenturaText.bodyMedium(fg)),
              if (subtitle case final explanation?) ...[
                SizedBox(height: tt.tightGap),
                Text(
                  explanation,
                  style: TenturaText.bodySmall(scheme.onSurfaceVariant),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
