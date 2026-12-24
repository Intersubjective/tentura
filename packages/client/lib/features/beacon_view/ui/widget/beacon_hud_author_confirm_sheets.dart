import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

/// Lightweight confirm before marking enough help from the author HUD.
Future<bool> showBeaconHudMarkEnoughHelpConfirmSheet({
  required BuildContext context,
}) {
  final l10n = L10n.of(context)!;
  return _showAuthorConfirmSheet(
    context: context,
    title: l10n.beaconHudConfirmMarkEnoughHelpTitle,
    body: [l10n.beaconHudConfirmMarkEnoughHelpBody],
    action: l10n.beaconHudConfirmMarkEnoughHelpAction,
    actionId: TestIds.beaconHudMarkEnoughHelpConfirm,
    footnote: l10n.beaconHudConfirmChangeLaterInStatus,
  );
}

/// Shared close-now confirm for every author close entry (HUD, status sheet,
/// My Work).
Future<bool> showBeaconCloseNowConfirmSheet({
  required BuildContext context,
  bool canCloseNow = true,
}) {
  final l10n = L10n.of(context)!;
  return _showAuthorConfirmSheet(
    context: context,
    title: l10n.beaconHudConfirmCloseNowTitle,
    body: [
      if (canCloseNow)
        l10n.beaconReviewCloseNowBody
      else
        l10n.beaconHudConfirmCloseNowBlockedBody,
    ],
    action: l10n.beaconHudConfirmCloseNowAction,
    actionId: TestIds.beaconCloseNowConfirm,
    enabled: canCloseNow,
  );
}

/// Shared reopen confirm.
Future<bool> showBeaconReopenConfirmSheet({required BuildContext context}) {
  final l10n = L10n.of(context)!;
  return _showAuthorConfirmSheet(
    context: context,
    title: l10n.beaconReviewReopenTitle,
    body: [l10n.beaconReviewReopenBodyNoSent],
    action: l10n.beaconReviewReopenConfirm,
  );
}

Future<bool> _showAuthorConfirmSheet({
  required BuildContext context,
  required String title,
  required List<String> body,
  required String action,
  String? actionId,
  String? footnote,
  bool enabled = true,
}) async {
  final l10n = L10n.of(context)!;
  var confirmed = false;
  await showTenturaAdaptiveSheet<void>(
    context: context,
    builder: (ctx) {
      final tt = ctx.tt;
      final bodyStyle = TenturaText.body(Theme.of(ctx).colorScheme.onSurface);
      return SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            tt.screenHPadding,
            tt.rowGap,
            tt.screenHPadding,
            tt.sectionGap + MediaQuery.paddingOf(ctx).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(ctx).textTheme.titleMedium),
              for (final paragraph in body) ...[
                SizedBox(height: tt.rowGap),
                Text(paragraph, style: bodyStyle),
              ],
              SizedBox(height: tt.sectionGap),
              TenturaSheetActions(
                cancelLabel: l10n.buttonCancel,
                onCancel: () => Navigator.of(ctx).pop(),
                primaryLabel: action,
                primaryKey: actionId == null ? null : TestIds.key(actionId),
                primaryIdentifier: actionId,
                onPrimary: enabled
                    ? () {
                        confirmed = true;
                        Navigator.of(ctx).pop();
                      }
                    : null,
              ),
              if (footnote != null) ...[
                SizedBox(height: tt.tightGap),
                Text(
                  footnote,
                  style: TenturaText.bodySmall(tt.textMuted),
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
  return confirmed;
}
