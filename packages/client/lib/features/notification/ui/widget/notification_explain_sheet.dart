import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/fcm_cubit.dart';

/// Our own explanation before the system permission dialog. Only "Turn on"
/// asks the system, inside that tap; closing the sheet any other way than the
/// two actions is not an answer and is not remembered.
Future<void> showNotificationExplainSheet(
  BuildContext context,
  FcmCubit cubit,
) => showTenturaAdaptiveSheet<void>(
  context: context,
  builder: (sheetContext) {
    final l10n = L10n.of(sheetContext)!;
    final tt = sheetContext.tt;
    return TenturaSheetBody(
      header: TenturaSheetHeader(title: l10n.notificationPromptTitle),
      footer: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: tt.screenHPadding,
          vertical: tt.rowGap,
        ),
        child: TenturaSheetActions(
          primaryLabel: l10n.notificationPromptAllow,
          primaryIdentifier: 'notification-explain-allow',
          onPrimary: () {
            unawaited(cubit.requestPermissionFromUser());
            Navigator.of(sheetContext).pop();
          },
          cancelLabel: l10n.notificationPromptDismiss,
          onCancel: () {
            unawaited(cubit.dismissPermissionPrompt());
            Navigator.of(sheetContext).pop();
          },
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.notificationPromptBody,
            style: TenturaText.body(tt.text),
          ),
          SizedBox(height: tt.rowGap),
          const NotificationExplainDetails(),
        ],
      ),
    );
  },
);

/// What will be pushed, as example cards, and the promise about it.
class NotificationExplainDetails extends StatelessWidget {
  const NotificationExplainDetails({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (icon, example) in [
          (Icons.inbox_outlined, l10n.notificationExampleRequest),
          (Icons.chat_bubble_outline, l10n.notificationExampleReply),
          (Icons.handshake_outlined, l10n.notificationExampleAccept),
        ]) ...[
          TenturaNotice.card(icon: icon, message: example),
          SizedBox(height: tt.tightGap),
        ],
        Text(
          l10n.notificationPromptPromise,
          style: TenturaText.bodySmall(tt.textMuted),
        ),
      ],
    );
  }
}
