import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/notification_browser.dart';

/// How to allow notifications again after a refusal, one step per line, or
/// null where this browser's steps are not known.
String? notificationUnblockSteps(
  L10n l10n,
  NotificationBrowser browser,
) => switch (browser) {
  NotificationBrowser.chromiumTab => l10n.notificationStepsBlockedChromium,
  NotificationBrowser.desktopFirefoxTab => l10n.notificationStepsBlockedFirefox,
  NotificationBrowser.macSafariTab => l10n.notificationStepsBlockedMacSafari,
  NotificationBrowser.iphoneApp => l10n.notificationStepsBlockedIphoneApp,
  NotificationBrowser.iphoneSafariTab ||
  NotificationBrowser.otherTab ||
  NotificationBrowser.otherApp => null,
};

/// What to say where notifications cannot be turned on here.
String notificationUnsupportedReason(
  L10n l10n,
  NotificationBrowser browser,
) => browser == NotificationBrowser.iphoneSafariTab
    ? l10n.notificationStepsAddToHomeScreen
    : l10n.setupNotificationsUnsupported;
