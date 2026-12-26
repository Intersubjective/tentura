import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/notification_browser.dart';
import '../bloc/fcm_cubit.dart';
import '../bloc/fcm_state.dart';
import 'notification_explain_sheet.dart';
import 'notification_permission_help.dart';

/// Notification settings row for this device's permission. Offers "Turn on"
/// while nobody has asked yet (also after the home banner was closed). Once
/// notifications are blocked it gives this browser's steps to allow them
/// again, or else points to the site settings (browser tab) or the device's
/// settings (installed app). Where they are unsupported it says so, or how to
/// get them on an iPhone. Shows nothing when granted or not yet known.
class NotificationPermissionDeviceTile extends StatelessWidget {
  const NotificationPermissionDeviceTile({
    this.cubit,
    this.inBrowserTab,
    super.key,
  });

  /// Defaults to the global [FcmCubit].
  final FcmCubit? cubit;

  /// Which general "blocked" text an unrecognised browser gets; detected
  /// when null.
  final bool? inBrowserTab;

  @override
  Widget build(BuildContext context) {
    final fcmCubit =
        cubit ??
        (GetIt.I.isRegistered<FcmCubit>() ? GetIt.I<FcmCubit>() : null);
    if (fcmCubit == null) return const SizedBox.shrink();
    return BlocBuilder<FcmCubit, FcmState>(
      bloc: fcmCubit,
      buildWhen: (p, c) => p.permissionStatus != c.permissionStatus,
      builder: (context, state) {
        final l10n = L10n.of(context)!;
        final tt = context.tt;
        return switch (state.permissionStatus) {
          NotificationPermissionStatus.notDetermined => ListTile(
            leading: Icon(Icons.notifications_outlined, color: tt.info),
            title: Text(l10n.notificationPermissionDeviceTitle),
            subtitle: Text(l10n.notificationPermissionDeviceOff),
            trailing: TenturaTextAction(
              minInteractive: true,
              label: l10n.notificationPromptAllow,
              onPressed: () =>
                  unawaited(showNotificationExplainSheet(context, fcmCubit)),
              semanticsIdentifier: 'notification-permission-allow',
            ),
          ),
          NotificationPermissionStatus.denied => ListTile(
            leading: Icon(Icons.notifications_off_outlined, color: tt.warn),
            title: Text(l10n.notificationPermissionDeviceTitle),
            subtitle: Text(
              notificationUnblockSteps(l10n, fcmCubit.browser) ??
                  ((inBrowserTab ??
                          fcmCubit.browser != NotificationBrowser.otherApp)
                      ? l10n.notificationPermissionBlocked
                      : l10n.notificationPermissionBlockedApp),
            ),
          ),
          NotificationPermissionStatus.unsupported => ListTile(
            leading: Icon(Icons.notifications_off_outlined, color: tt.warn),
            title: Text(l10n.notificationPermissionDeviceTitle),
            subtitle: Text(
              notificationUnsupportedReason(l10n, fcmCubit.browser),
            ),
          ),
          NotificationPermissionStatus.granted ||
          null => const SizedBox.shrink(),
        };
      },
    );
  }
}
