import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

/// Shared layout for lineage and hierarchy parent references.
///
/// [TenturaListRow] reserves interactive height for static rows and replaces
/// their spoken content when given a label. Parent references need a compact
/// unavailable row and keep the title alongside the linked button label.
class BeaconParentLinkRow extends StatelessWidget {
  const BeaconParentLinkRow.linked({
    required String parentBeaconId,
    required String semanticsLabel,
    required this.icon,
    required this.title,
    this.eyebrow,
    this.titleMaxLines,
    Key? tapKey,
    super.key,
  }) : _link = (
         beaconId: parentBeaconId,
         semanticsLabel: semanticsLabel,
         key: tapKey,
       );

  const BeaconParentLinkRow.unlinked({required this.title, super.key})
    : icon = Icons.link_off_outlined,
      eyebrow = null,
      titleMaxLines = null,
      _link = null;

  final IconData icon;
  final String title;
  final String? eyebrow;
  final int? titleMaxLines;
  final ({String beaconId, String semanticsLabel, Key? key})? _link;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tt = context.tt;
    final link = _link;
    final row = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: tt.screenHPadding,
        vertical: tt.rowGap * 0.5,
      ),
      child: Row(
        children: [
          Icon(icon, size: tt.iconSize, color: tt.textMuted),
          SizedBox(width: tt.iconTextGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (eyebrow case final text?)
                  Text(
                    text,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                if (title.isNotEmpty)
                  Text(
                    title,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: link == null
                          ? theme.colorScheme.onSurfaceVariant
                          : theme.colorScheme.primary,
                    ),
                    maxLines: titleMaxLines,
                    overflow: titleMaxLines == null
                        ? null
                        : TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          if (link != null)
            Icon(
              Icons.chevron_right,
              size: tt.iconSize,
              color: tt.textMuted,
            ),
        ],
      ),
    );
    if (link == null) return row;
    return Semantics(
      button: true,
      label: link.semanticsLabel,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: link.key,
          onTap: () => GetIt.I<AppNavigator>().openBeacon(link.beaconId),
          child: ConstrainedBox(
            constraints: TenturaSpacing.interactiveMinConstraints,
            child: row,
          ),
        ),
      ),
    );
  }
}
