import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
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
