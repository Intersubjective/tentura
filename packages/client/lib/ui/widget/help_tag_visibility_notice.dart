import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Explains how a help-tag signal is attributed, without changing
/// the draft or outcome on the screen beneath the sheet.
Widget helpTagVisibilityNotice(
  BuildContext context, {
  required String message,
}) {
  final l10n = L10n.of(context)!;
  return TenturaNotice(
    message: message,
    actionLabel: l10n.helpTagVisibilityLink,
    onAction: () => unawaited(_showVisibilitySheet(context, l10n)),
  );
}

Future<void> _showVisibilitySheet(
  BuildContext context,
  L10n l10n,
) => showTenturaAdaptiveSheet<void>(
  context: context,
  useRootNavigator: true,
  builder: (context) {
    final tt = context.tt;
    return TenturaSheetBody(
      header: TenturaSheetHeader(title: l10n.helpTagVisibilityLink),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.helpTagVisibilityPerson, style: TenturaText.body(tt.text)),
          SizedBox(height: tt.rowGap),
          Text(l10n.helpTagVisibilityBeacon, style: TenturaText.body(tt.text)),
          SizedBox(height: tt.rowGap),
          Text(
            l10n.helpTagVisibilityFallback,
            style: TenturaText.body(tt.text),
          ),
        ],
      ),
    );
  },
);
