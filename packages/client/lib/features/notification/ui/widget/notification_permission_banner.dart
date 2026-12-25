import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/fcm_cubit.dart';
import '../bloc/fcm_state.dart';
import 'notification_explain_sheet.dart';
import 'notification_permission_help.dart';

/// The device permission row in Finish setup. Only the explicit Turn on
/// action can ask the device for permission.
class NotificationPermissionBanner extends StatelessWidget {
  const NotificationPermissionBanner({required this.cubit, super.key});

  final FcmCubit cubit;

  @override
  Widget build(BuildContext context) =>
      BlocSelector<
        FcmCubit,
        FcmState,
        ({NotificationPermissionStatus? permission, bool canAsk})
      >(
        bloc: cubit,
        selector: (state) => (
          permission: state.permissionStatus,
          canAsk: state.showsPermissionPrompt,
        ),
        builder: (context, state) {
          final l10n = L10n.of(context)!;
          if (state.canAsk) {
            return TenturaNotice(
              icon: Icons.notifications_outlined,
              title: l10n.notificationPromptTitle,
              message: l10n.notificationPromptBody,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: context.tt.iconTextGap,
                    children: [
                      TenturaTextAction(
                        label: l10n.notificationPromptAllow,
                        minInteractive: true,
                        onPressed: () =>
                            unawaited(cubit.requestPermissionFromUser()),
                        semanticsIdentifier: 'notification-prompt-allow',
                      ),
                      TenturaTextAction(
                        label: l10n.notificationPromptDismiss,
                        minInteractive: true,
                        tone: TenturaTone.neutral,
                        onPressed: () =>
                            unawaited(cubit.dismissPermissionPrompt()),
                        semanticsIdentifier: 'notification-prompt-dismiss',
                      ),
                    ],
                  ),
                  // Below the actions, so Turn on stays in view at large text.
                  const NotificationExplainDetails(),
                ],
              ),
            );
          }
          final reason = switch (state.permission) {
            NotificationPermissionStatus.denied => [
              l10n.setupNotificationsBlocked,
              ?notificationUnblockSteps(l10n, cubit.browser),
            ].join('\n'),
            NotificationPermissionStatus.unsupported =>
              notificationUnsupportedReason(l10n, cubit.browser),
            _ => null,
          };
          return reason == null
              ? const SizedBox.shrink()
              : TenturaNotice(
                  icon: Icons.notifications_off_outlined,
                  title: l10n.notificationSettings,
                  message: reason,
                );
        },
      );
}
