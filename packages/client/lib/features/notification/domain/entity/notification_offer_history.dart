/// Actions that are a good moment to offer notifications. Each leads to at
/// most one offer per account on this device.
enum NotificationOfferTrigger { requestShared, helpOffered, invitationAccepted }

/// What this device remembers about offering notifications to one account.
final class NotificationOfferHistory {
  const NotificationOfferHistory({
    this.sessions = 0,
    this.offers = 0,
    this.usedTriggers = const {},
    this.snoozedAt,
  });

  /// App starts (or sign-ins) seen for the account.
  final int sessions;

  /// Offer sheets shown, answered or not.
  final int offers;

  final Set<NotificationOfferTrigger> usedTriggers;

  /// The latest "Not now".
  final DateTime? snoozedAt;

  NotificationOfferHistory copyWith({
    int? sessions,
    int? offers,
    Set<NotificationOfferTrigger>? usedTriggers,
    DateTime? snoozedAt,
  }) => NotificationOfferHistory(
    sessions: sessions ?? this.sessions,
    offers: offers ?? this.offers,
    usedTriggers: usedTriggers ?? this.usedTriggers,
    snoozedAt: snoozedAt ?? this.snoozedAt,
  );
}
