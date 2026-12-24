import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

Future<String?> _showInboxNoteDialog(
  BuildContext context, {
  required String title,
  required String hint,
}) {
  final l10n = L10n.of(context)!;
  return TenturaTextPromptDialog.show<String>(
    context: context,
    title: title,
    decoration: InputDecoration(
      hintText: hint,
      border: const OutlineInputBorder(),
    ),
    maxLines: 4,
    maxLength: 200,
    countCodeUnits: false,
    submitOnDone: false,
    confirmLabel: l10n.buttonOk,
    onSubmit: (value) async => value.trim(),
  );
}

/// Returns optional rejection message, or null if cancelled.
Future<String?> showRejectionDialog(BuildContext context) {
  final l10n = L10n.of(context)!;
  return _showInboxNoteDialog(
    context,
    title: l10n.rejectionDialogTitle,
    hint: l10n.rejectionDialogHint,
  );
}

/// «Не смогу» on an author invitation (#725): the dialog keeps the
/// button's words ("Can't make it?"), not the forward path's "Can't help?".
Future<String?> showInviteDeclineDialog(BuildContext context) {
  final l10n = L10n.of(context)!;
  return _showInboxNoteDialog(
    context,
    title: l10n.inviteDeclineDialogTitle,
    hint: l10n.rejectionDialogHint,
  );
}

/// Inbox card dismiss (X) — same reject action, inbox-oriented copy.
Future<String?> showInboxDismissDialog(BuildContext context) {
  final l10n = L10n.of(context)!;
  return _showInboxNoteDialog(
    context,
    title: l10n.inboxDismissDialogTitle,
    hint: l10n.inboxDismissDialogHint,
  );
}
