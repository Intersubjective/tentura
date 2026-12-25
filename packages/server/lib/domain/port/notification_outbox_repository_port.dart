import 'package:tentura_server/domain/entity/notification_category.dart';
import 'package:tentura_server/domain/entity/notification_outbox_item_entity.dart';

/// Durable per-recipient notification store (Notification Center + digest).
abstract interface class NotificationOutboxRepositoryPort {
  /// Marks the matching unread row emailed (so the digest skips it).
  /// Marks every still-unemailed receipt of one channel collapse family for
  /// one account. Since U05b the channel layer sends **one** notification per
  /// family, so one send settles the whole family's digest debt.
  Future<int> markEmailedByChannelCollapseKey({
    required String accountId,
    required String channelCollapseKey,
  });

  /// Marks the given outbox ids emailed.
  Future<int> markEmailed(List<String> ids);

  /// Accounts with ordinary digest candidates or unsummarized reviews.
  Future<List<String>> accountsWithPendingEmail();

  /// Atomically cover all currently visible, outstanding review revisions.
  /// Returns true only for the worker that should include the generic line.
  Future<bool> claimReviewDigest(
    String accountId,
    DateTime now,
    DateTime cutoff,
  );

  /// Records that a digest with the claimed review line was sent at [now].
  Future<void> markReviewDigestSent(String accountId, DateTime now);

  /// Digest cadence watermark, including review-only sends on weekly cadence.
  /// A claim whose send failed does not count.
  Future<DateTime?> lastEmailedAt(String accountId);

  /// Not-yet-emailed rows for an account (for the digest).
  Future<List<NotificationOutboxItemEntity>> pendingForAccount(
    String accountId,
  );

  /// Pending, readable email content for one delivery family. Applies the
  /// same Post and sender suppression as the digest read path.
  Future<List<NotificationOutboxItemEntity>> pendingForChannelCollapseKey({
    required String accountId,
    required String channelCollapseKey,
  });

  /// How many emails were sent to [accountId] for [category] within [window]
  /// (cooldown / anti-flood).
  Future<int> countRecentEmailsByCategory({
    required String accountId,
    required NotificationCategory category,
    required Duration window,
  });

  /// Retention: deletes seen+emailed rows older than [age] only after any
  /// channel handoff has reached a terminal state. Returns the count.
  Future<int> deleteSettledOlderThan(Duration age);
}
