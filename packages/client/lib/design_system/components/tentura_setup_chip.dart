import 'package:flutter/material.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../tentura_spacing.dart';
import '../tentura_tokens.dart';
import 'tentura_count_badge.dart';

/// A compact setup action with a neutral count badge, localized tooltip, and
/// the Material button's padded touch target.
class TenturaSetupChip extends StatelessWidget {
  const TenturaSetupChip({required this.count, required this.onTap, super.key});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context) ?? lookupL10n(const Locale('en'));
    final label = l10n.setupChipLabel(count);
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        backgroundColor: tt.inset,
        foregroundColor: tt.icon,
        minimumSize: const Size(0, TenturaSpacing.setupChipHeight),
        padding: EdgeInsets.symmetric(horizontal: tt.iconTextGap),
        shape: const StadiumBorder(),
        tapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.standard,
      ),
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Semantics(
          label: label,
          excludeSemantics: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.settings_suggest_outlined, size: tt.iconSize),
              SizedBox(width: tt.iconTextGap),
              TenturaCountBadge.neutral(count: count),
            ],
          ),
        ),
      ),
    );
  }
}
