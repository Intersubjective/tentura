import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/exception/trust_removal.dart';
import 'package:tentura/ui/l10n/l10n.dart';

Future<bool?> showFriendRemovalConfirmation(BuildContext context, String name) {
  final l10n = L10n.of(context)!;
  final question = l10n.confirmFriendRemoval(name);
  return TenturaConfirmDialog.show(
    context: context,
    title: question,
    semanticLabel: question,
    useRootNavigator: true,
    confirmLabel: l10n.removeFromMyField,
    cancelLabel: l10n.buttonCancel,
  );
}

/// A server refusal is separate from the ordinary action confirmation. Never
/// interpret a dismissal, a generic retry or an earlier prompt as consent.
Future<bool> confirmTrustLoss(
  BuildContext context,
  TrustRemovalWarning warning, {
  bool blocking = false,
}) async {
  final l10n = L10n.of(context)!;
  final last = warning == TrustRemovalWarning.lastConnection;
  final forbidden = last && !blocking;
  final confirmed = await TenturaConfirmDialog.show(
    context: context,
    useRootNavigator: true,
    title: last ? l10n.lastConnectionTitle : l10n.soleSupportTitle,
    content: last
        ? (blocking ? l10n.blockLastConnection : l10n.lastConnectionBody)
        : l10n.soleSupportBody,
    acknowledgeOnly: forbidden,
    destructive: !forbidden,
    confirmLabel: forbidden
        ? l10n.buttonOk
        : blocking
        ? l10n.blockConfirmButton
        : l10n.removeFromMyField,
    cancelLabel: l10n.buttonCancel,
  );
  return !forbidden && confirmed == true && context.mounted;
}

/// Returns false when cancelled or refused. Re-check the hard stop even on
/// the confirmed attempt: the graph may have changed while the dialog was up.
Future<bool> runWithTrustWarning(
  BuildContext context,
  Future<void> Function(bool confirmed) write, {
  bool blocking = false,
}) async {
  var confirmed = false;
  while (context.mounted) {
    try {
      await write(confirmed);
      return true;
    } on Exception catch (error) {
      final warning = TrustRemovalWarning.from(error);
      if (warning == null ||
          (confirmed && warning != TrustRemovalWarning.lastConnection))
        rethrow;
      if (!context.mounted ||
          !await confirmTrustLoss(context, warning, blocking: blocking))
        return false;
      if (confirmed) return false;
      confirmed = true;
    }
  }
  return false;
}
