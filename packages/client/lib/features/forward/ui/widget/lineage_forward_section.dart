import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

Widget buildLineageForwardSection(
  BuildContext context, {
  required VoidCallback onClear,
}) {
  final l10n = L10n.of(context)!;
  final tt = context.tt;
  return Padding(
    padding: EdgeInsetsDirectional.only(
      start: tt.screenHPadding,
      end: tt.screenHPadding,
      bottom: tt.tightGap,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.history, size: tt.iconSize, color: tt.textMuted),
            SizedBox(width: tt.iconTextGap),
            Expanded(
              child: TenturaSectionHeader(
                label: l10n.beaconLineageForwardSectionTitle,
                trailing: IconButton(
                  tooltip: l10n.beaconLineageForwardSectionHelp,
                  onPressed: () async {
                    await showDialog<void>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        content: Text(l10n.beaconLineageForwardSectionHelp),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            child: Text(l10n.buttonDismiss),
                          ),
                        ],
                      ),
                    );
                  },
                  icon: Icon(Icons.info_outline, color: tt.textMuted),
                ),
              ),
            ),
          ],
        ),
        Text(
          l10n.beaconLineageAutoSelectHint,
          style: TenturaText.bodySmall(tt.textMuted),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: onClear,
            child: Text(l10n.beaconLineageClearSuggestions),
          ),
        ),
      ],
    ),
  );
}

String lineageReasonLabel(L10n l10n, String code, {String? arg}) =>
    switch (code) {
      'lineageReasonHelpedBefore' => l10n.lineageReasonHelpedBefore,
      'lineageReasonReviewedHelpful' => l10n.lineageReasonReviewedHelpful,
      'lineageReasonRoutedHelp' => l10n.lineageReasonRoutedHelp,
      'lineageReasonPrivateTag' => l10n.lineageReasonPrivateTag(arg ?? ''),
      _ => code,
    };
