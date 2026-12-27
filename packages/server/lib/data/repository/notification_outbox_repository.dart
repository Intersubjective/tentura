import 'dart:convert';
import 'package:tentura_server/domain/entity/forward_helped_content.dart';

import 'package:injectable/injectable.dart';

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/entity/notification_category.dart';
import 'package:tentura_server/domain/entity/digest_post_content.dart';
import 'package:tentura_server/domain/notification/notification_excerpt.dart';
import 'package:tentura_server/domain/entity/notification_kind.dart';
import 'package:tentura_server/domain/entity/notification_outbox_item_entity.dart';
import 'package:tentura_server/domain/entity/notification_priority.dart';
import 'package:tentura_server/domain/port/notification_outbox_repository_port.dart';

import '../database/query_row_timestamp.dart';
import '../database/tentura_db.dart';
import 'attention_dismissible_sql.dart';
import 'person_visibility_repository.dart';
import 'statement_revision_projection.dart';

@Singleton(
  as: NotificationOutboxRepositoryPort,
  env: [Environment.dev, Environment.prod],
)
class NotificationOutboxRepository implements NotificationOutboxRepositoryPort {
  const NotificationOutboxRepository(this._database);

  final TenturaDb _database;

  /// A forward's receipt has no push or email decided for it only when the
  /// forward was delivered quietly; then nothing of it may reach an email.
  /// Other receipts without push keep their place in the digest.
  static const _quietForward = '''
(kind = 'newRelay' AND EXISTS (
  SELECT 1 FROM public.attention_occurrence_recipient decided
  WHERE decided.occurrence_id = notification_outbox.occurrence_id
    AND decided.account_id = notification_outbox.account_id
    AND NOT decided.channel_eligible))''';

  static final _emailEligible =
      'NOT $_quietForward AND '
      "NOT ${AttentionDismissibleSql.fieldPersonLink('notification_outbox')} "
      "AND presentation_key IS DISTINCT FROM '$kRequestForwardLapsedPresentationKey' "
      "AND presentation_key IS DISTINCT FROM '$kRequestForwardOfferedPresentationKey' "
      "AND presentation_key IS DISTINCT FROM '$kStatementReviewPresentationKey' "
      "AND presentation_key IS DISTINCT FROM '$kStatementResponsePresentationKey' "
      "AND presentation_key IS DISTINCT FROM '$kFeedbackPromptPresentationKey'";

  static const _columns = '''
id, account_id, category, kind, priority,
title, body, action_url, created_at, read_at, collapsed_count,
beacon_id, coordination_item_id, actor_user_id,
seen_at, source_event_key, destination_kind, target_entity_id,
presentation_key, presentation_payload::text AS presentation_payload,
in_app_preference_class, suppression_class, access_policy
''';

  /// [channelCollapseKey] is the persisted channel collapse key — the value
  /// dispatch writes to `notification_outbox.dedup_key` and carries in the
  /// frozen delivery payload. It is matched as stored rather than rebuilt
  /// here, so there is exactly one place that composes it. The account is
  /// nonetheless an explicit predicate: the marking is per-account by
  /// definition, and it must not depend on the account id happening to be
  /// embedded in that string.
  @override
  Future<int> markEmailedByChannelCollapseKey({
    required String accountId,
    required String channelCollapseKey,
  }) => _database.customUpdate(
    'UPDATE public.notification_outbox SET emailed_at = now() '
    r'WHERE dedup_key = $1 AND account_id = $2 AND emailed_at IS NULL',
    variables: [
      Variable<String>(channelCollapseKey),
      Variable<String>(accountId),
    ],
    updateKind: UpdateKind.update,
  );

  @override
  Future<int> markEmailed(List<String> ids) async {
    if (ids.isEmpty) {
      return 0;
    }
    final placeholders = List.generate(
      ids.length,
      (i) => '\$${i + 1}',
    ).join(',');
    return _database.customUpdate(
      'UPDATE public.notification_outbox SET emailed_at = now() '
      'WHERE emailed_at IS NULL AND id IN ($placeholders)',
      variables: [for (final id in ids) Variable<String>(id)],
      updateKind: UpdateKind.update,
    );
  }

  static const _uncoveredReviews =
      '''
FROM public.attributed_statement s
JOIN public.statement_revision r ON r.id = s.current_revision_id
WHERE s.subject_id = p.account_id AND $undecidedReview
  AND NOT EXISTS (
    SELECT 1 FROM public.statement_review_digest_receipt WHERE revision_id = r.id
  )
''';

  @override
  Future<List<String>> accountsWithPendingEmail() async {
    final rows = await _database.customSelect('''
SELECT account_id FROM public.notification_outbox
WHERE emailed_at IS NULL AND $_emailEligible
UNION
SELECT p.account_id FROM public.notification_preference p
WHERE p.statement_review_digest AND p.email_digest <> 'off'
  AND EXISTS (SELECT 1 $_uncoveredReviews)
''').get();
    return [for (final row in rows) row.read<String>('account_id')];
  }

  /// Serialize on the preference row, not on individual reviews: concurrent
  /// workers must never split different revisions into separate emails. The
  /// receipts and watermark commit together before the transport handoff.
  @override
  Future<bool> claimReviewDigest(
    String accountId,
    DateTime now,
    DateTime cutoff,
  ) async {
    final row = await _database
        .customSelect(
          '''
WITH due AS (
  SELECT account_id FROM public.notification_preference
  WHERE account_id = \$1 AND statement_review_digest AND email_digest <> 'off'
    AND (snooze_until IS NULL OR snooze_until <= \$2)
    AND (last_statement_review_digest_at IS NULL OR last_statement_review_digest_at <= \$3)
  FOR UPDATE
), covered AS (
  INSERT INTO public.statement_review_digest_receipt (revision_id)
  SELECT review.id FROM due p CROSS JOIN LATERAL (
    SELECT r.id $_uncoveredReviews
      AND r.created_at > \$4
      AND (SELECT ${PersonVisibilityRepository.mutualPeer}
           FROM (SELECT s.subject_id AS ego, s.author_id AS peer,
                        \$5::text AS context) pair)
  ) review
  ON CONFLICT DO NOTHING RETURNING 1
)
UPDATE public.notification_preference SET last_statement_review_digest_at = \$2
WHERE account_id = \$1 AND EXISTS (SELECT 1 FROM covered)
RETURNING 1
''',
          variables: [
            Variable.withString(accountId),
            statementTime(now),
            statementTime(cutoff),
            pendingCutoff(now),
            Variable.withString(kConstellationContext),
          ],
        )
        .getSingleOrNull();
    return row != null;
  }

  @override
  Future<void> markReviewDigestSent(String accountId, DateTime now) =>
      _database.customUpdate(
        'UPDATE public.notification_preference '
        r'SET statement_review_digest_sent_at = $2 WHERE account_id = $1',
        variables: [Variable.withString(accountId), statementTime(now)],
        updateKind: UpdateKind.update,
      );

  @override
  Future<DateTime?> lastEmailedAt(String accountId) async {
    final row = await _database
        .customSelect(
          r'''
SELECT greatest(
  (SELECT max(emailed_at) FROM public.notification_outbox WHERE account_id = $1),
  (SELECT statement_review_digest_sent_at FROM public.notification_preference
   WHERE account_id = $1 AND email_digest = 'weekly')
) AS m
''',
          variables: [Variable<String>(accountId)],
        )
        .getSingle();
    return readRowTimestamp(row, 'm');
  }

  /// Inspection includes emailed, read and seen receipts, without marking any.
  Future<List<NotificationOutboxItemEntity>> forDevEvidence(String accountId) =>
      _database
          .customSelect(
            '''
SELECT $_columns, NULL::text AS post_body, NULL::text AS sender_name
FROM public.notification_outbox WHERE account_id = \$1
ORDER BY created_at DESC, id DESC
''',
            variables: [Variable(accountId)],
          )
          .map(_mapRow)
          .get();

  @override
  Future<List<NotificationOutboxItemEntity>> pendingForAccount(
    String accountId,
  ) => _pending(accountId);

  @override
  Future<List<NotificationOutboxItemEntity>> pendingForChannelCollapseKey({
    required String accountId,
    required String channelCollapseKey,
  }) => _pending(accountId, channelCollapseKey: channelCollapseKey);

  Future<List<NotificationOutboxItemEntity>> _pending(
    String accountId, {
    String? channelCollapseKey,
  }) async {
    final rows = await _database
        .customSelect(
          '''
SELECT pending.*,
  root.body AS post_body, actor.display_name AS sender_name,
  share.note AS sender_note
FROM (
  SELECT $_columns FROM public.notification_outbox
  WHERE account_id = \$1 AND emailed_at IS NULL AND $_emailEligible
    AND (\$2::text IS NULL OR dedup_key = \$2)
    AND NOT (
      kind = 'newRelay'
      AND EXISTS (SELECT 1 FROM public.beacon post
                  WHERE post.id = beacon_id AND post.kind = 1)
      AND (
        public.block_hides(account_id, actor_user_id)
        OR EXISTS (
          SELECT 1 FROM public.notification_beacon_mute mute
          WHERE mute.account_id = notification_outbox.account_id
            AND mute.beacon_id = notification_outbox.beacon_id
            AND (mute.muted_until IS NULL OR mute.muted_until > now())
        )
      )
    )
) pending
LEFT JOIN public.beacon b ON b.id = pending.beacon_id AND b.kind = 1
  AND public.beacon_can_read_content(b.id, pending.account_id)
LEFT JOIN public.beacon_room_message root ON root.id = b.post_root_message_id
LEFT JOIN public."user" actor ON actor.id = pending.actor_user_id
LEFT JOIN LATERAL (
  SELECT edge.note FROM public.beacon_forward_edge edge
  WHERE edge.beacon_id = b.id AND edge.sender_id = pending.actor_user_id
    AND edge.recipient_id = pending.account_id AND edge.cancelled_at IS NULL
    AND NOT edge.quiet_delivery
  ORDER BY edge.created_at DESC, edge.id DESC LIMIT 1
) share ON true
ORDER BY pending.created_at DESC, pending.id
''',
          variables: [
            Variable<String>(accountId),
            Variable<String>(channelCollapseKey),
          ],
        )
        .get();
    return [for (final row in rows) _mapRow(row)];
  }

  @override
  Future<int> countRecentEmailsByCategory({
    required String accountId,
    required NotificationCategory category,
    required Duration window,
  }) async {
    final since = DateTime.timestamp().subtract(window);
    final row = await _database
        .customSelect(
          'SELECT COUNT(*)::int AS c FROM public.notification_outbox '
          r'WHERE account_id = $1 AND category = $2 '
          r'AND emailed_at IS NOT NULL AND emailed_at >= $3::timestamptz',
          variables: [
            Variable<String>(accountId),
            Variable<String>(category.name),
            Variable<String>(since.toUtc().toIso8601String()),
          ],
        )
        .getSingle();
    return row.read<int>('c');
  }

  /// Age-based retention over the read axis.
  ///
  /// D17: clearing is not deletion. The window may only remove what carries no
  /// attention any more, so the predicate keeps
  /// * live obligations (`requires_action` with no `settlement_kind`) — U06a,
  /// * uncleared optionals (`requires_action = false AND cleared_at IS NULL`),
  /// * anything ever cleared (`cleared_at IS NOT NULL`),
  /// * every post-cutover receipt (`occurrence_id IS NOT NULL`) — the
  ///   immutable dispatch identity from U05 marks attention-bearing history.
  ///
  /// What remains deletable is the pre-cutover slice only: legacy rows with no
  /// `occurrence_id` whose obligation is already settled and which were never
  /// cleared, once seen, emailed, older than [age] and free of a pending or
  /// leased channel handoff. This table is therefore bounded by account
  /// erasure (m0125 CASCADE) and by that shrinking legacy slice, not by [age].
  @override
  Future<int> deleteSettledOlderThan(Duration age) async {
    final before = DateTime.timestamp().subtract(age);
    return _database.customUpdate(
      'DELETE FROM public.notification_outbox '
      r'''
WHERE seen_at IS NOT NULL
  AND emailed_at IS NOT NULL
  AND created_at < $1::timestamptz
  AND NOT (requires_action = true AND settlement_kind IS NULL)
  AND NOT (requires_action = false AND cleared_at IS NULL)
  AND cleared_at IS NULL
  AND occurrence_id IS NULL
  AND NOT EXISTS (
    SELECT 1 FROM public.attention_channel_delivery delivery
    WHERE delivery.receipt_id = notification_outbox.id
      AND delivery.status IN ('pending', 'leased')
  )''',
      variables: [Variable<String>(before.toUtc().toIso8601String())],
      updateKind: UpdateKind.delete,
    );
  }

  NotificationOutboxItemEntity _mapRow(QueryRow row) {
    final payload = Map<String, Object?>.from(
      jsonDecode(row.read<String>('presentation_payload')) as Map,
    );
    final note = switch (payload['excerpt']) {
      final String value => value,
      _ => '',
    };
    return NotificationOutboxItemEntity(
      id: row.read<String>('id'),
      accountId: row.read<String>('account_id'),
      category:
          notificationCategoryFromName(row.read<String>('category')) ??
          NotificationCategory.coordination,
      kind: _kindFromName(row.read<String>('kind')),
      priority: _priorityFromName(row.read<String>('priority')),
      title: row.read<String>('title'),
      body: row.read<String>('body'),
      actionUrl: row.read<String>('action_url'),
      createdAt: readRowTimestamp(row, 'created_at')!,
      readAt: readRowTimestamp(row, 'read_at'),
      collapsedCount: row.read<int>('collapsed_count'),
      beaconId: row.readNullable<String>('beacon_id'),
      digestPost: switch (row.readNullable<String>('post_body')) {
        final body? => DigestPostContent(
          excerpt: notificationExcerpt(body, maxChars: 140),
          senderName: row.readNullable<String>('sender_name') ?? '',
          senderNote: note.isNotEmpty
              ? note
              : row.readNullable<String>('sender_note') ?? '',
        ),
        null => null,
      },
      coordinationItemId: row.readNullable<String>('coordination_item_id'),
      actorUserId: row.readNullable<String>('actor_user_id'),
      // Prefer the receipt's event-time name so recognized English copy still
      // matches after a profile rename. Older receipts use the joined profile.
      actorDisplayName: switch (payload['actorName']) {
        final String name when name.isNotEmpty => name,
        _ => row.readNullable<String>('sender_name') ?? '',
      },
      seenAt: readRowTimestamp(row, 'seen_at'),
      sourceEventKey: row.readNullable<String>('source_event_key'),
      destinationKind: row.readNullable<String>('destination_kind'),
      targetEntityId: row.readNullable<String>('target_entity_id'),
      presentationKey: row.readNullable<String>('presentation_key'),
      presentationPayload: payload,
      forwardHelped: ForwardHelpedContent.fromPayload(payload),
      inAppPreferenceClass: row.readNullable<String>(
        'in_app_preference_class',
      ),
      suppressionClass: row.read<String>('suppression_class'),
      accessPolicy: attentionAccessPolicyFromWireName(
        row.read<String>('access_policy'),
      ),
    );
  }

  static NotificationKind _kindFromName(String name) =>
      NotificationKind.values.firstWhere(
        (k) => k.name == name,
        orElse: () => NotificationKind.coordinationChanged,
      );

  static NotificationPriority _priorityFromName(String name) =>
      NotificationPriority.values.firstWhere(
        (p) => p.name == name,
        orElse: () => NotificationPriority.normal,
      );
}
