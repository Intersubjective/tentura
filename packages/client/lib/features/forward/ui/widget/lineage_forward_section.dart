import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/tentura_info_hint_button.dart';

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
                trailing: TenturaInfoHintButton(
                  fullText: l10n.beaconLineageForwardSectionHelp,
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
