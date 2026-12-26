import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/tentura_info_hint_button.dart';

/// «Can help»: people from the viewer's own similar past Requests.
Widget buildLineageForwardSection(
  BuildContext context, {
  required int count,
  required VoidCallback onClear,
}) {
  final l10n = L10n.of(context)!;
  return TenturaSectionHeader(
    label: l10n.forwardSectionCanHelp,
    count: count,
    inset: true,
    trailing: buildLineageForwardSectionActions(context, onClear: onClear),
  );
}

/// What «Can help» means, and the way to drop it.
Widget buildLineageForwardSectionActions(
  BuildContext context, {
  required VoidCallback onClear,
}) {
  final l10n = L10n.of(context)!;
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      TenturaInfoHintButton(
        fullText:
            '${l10n.beaconLineageForwardSectionTitle}. '
            '${l10n.beaconLineageForwardSectionHelp} '
            '${l10n.beaconLineageAutoSelectHint}',
      ),
      IconButton(
        tooltip: l10n.beaconLineageClearSuggestions,
        icon: const Icon(Icons.close),
        onPressed: onClear,
      ),
    ],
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
