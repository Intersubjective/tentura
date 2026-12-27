/// Notification categories, in display order (mirrors the server).
enum NotificationSettingsCategory {
  asksOfMe,
  unblocksMe,
  coordination,
  connections,
  ambient,
  postsSharedWithMe,
}

/// Email digest cadence (mirrors the server `DigestCadence`).
enum NotificationDigestCadence { off, daily, weekly }

/// The only noisy Updates classes users may mute in-app. Mandatory and
/// standard receipts intentionally have no value in this enum.
enum InAppNotificationClass { coordinationChurn, requestProgress }

NotificationDigestCadence digestFromName(String? name) {
  for (final c in NotificationDigestCadence.values) {
    if (c.name == name) {
      return c;
    }
  }
  return NotificationDigestCadence.off;
}

/// Account notification preferences, as edited by the settings screen.
class NotificationSettings {
  const NotificationSettings({
    required this.pushCategories,
    required this.emailCategories,
    required this.tzOffsetMinutes,
    required this.emailDigest,
    required this.lockScreenSafe,
    this.statementReviewDigest = false,
    this.mutedInAppEventClasses = const {},
    this.quietHoursStart,
    this.quietHoursEnd,
    this.snoozeUntil,
  });

  factory NotificationSettings.empty() => const NotificationSettings(
    pushCategories: {},
    emailCategories: {},
    tzOffsetMinutes: 0,
    emailDigest: NotificationDigestCadence.daily,
    lockScreenSafe: false,
  );

  final Set<NotificationSettingsCategory> pushCategories;
  final Set<NotificationSettingsCategory> emailCategories;
  final int? quietHoursStart;
  final int? quietHoursEnd;
  final int tzOffsetMinutes;
  final NotificationDigestCadence emailDigest;

  /// Opt-in to statement reviews in the email digest; kept while [emailDigest]
  /// is off.
  final bool statementReviewDigest;
  final bool lockScreenSafe;
  final Set<InAppNotificationClass> mutedInAppEventClasses;
  final DateTime? snoozeUntil;

  bool get hasQuietHours => quietHoursStart != null && quietHoursEnd != null;

  bool isEnabled(NotificationSettingsCategory c, {required bool email}) =>
      (email ? emailCategories : pushCategories).contains(c);

  NotificationSettings copyWith({
    Set<NotificationSettingsCategory>? pushCategories,
    Set<NotificationSettingsCategory>? emailCategories,
    int? quietHoursStart,
    int? quietHoursEnd,
    bool clearQuietHours = false,
    int? tzOffsetMinutes,
    NotificationDigestCadence? emailDigest,
    bool? statementReviewDigest,
    bool? lockScreenSafe,
    Set<InAppNotificationClass>? mutedInAppEventClasses,
    DateTime? snoozeUntil,
    bool clearSnooze = false,
  }) => NotificationSettings(
    pushCategories: pushCategories ?? this.pushCategories,
    emailCategories: emailCategories ?? this.emailCategories,
    quietHoursStart: clearQuietHours
        ? null
        : (quietHoursStart ?? this.quietHoursStart),
    quietHoursEnd: clearQuietHours
        ? null
        : (quietHoursEnd ?? this.quietHoursEnd),
    tzOffsetMinutes: tzOffsetMinutes ?? this.tzOffsetMinutes,
    emailDigest: emailDigest ?? this.emailDigest,
    statementReviewDigest: statementReviewDigest ?? this.statementReviewDigest,
    lockScreenSafe: lockScreenSafe ?? this.lockScreenSafe,
    mutedInAppEventClasses:
        mutedInAppEventClasses ?? this.mutedInAppEventClasses,
    snoozeUntil: clearSnooze ? null : (snoozeUntil ?? this.snoozeUntil),
  );

  static NotificationSettingsCategory? categoryFromName(String name) {
    for (final c in NotificationSettingsCategory.values) {
      if (c.name == name) {
        return c;
      }
    }
    return null;
  }

  static InAppNotificationClass? inAppClassFromName(String name) {
    for (final value in InAppNotificationClass.values) {
      if (value.name == name) return value;
    }
    return null;
  }
}
