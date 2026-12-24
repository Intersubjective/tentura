import 'dart:convert';
import 'package:tentura_server/domain/entity/forward_helped_content.dart';

import 'package:injectable/injectable.dart';
import 'package:postgres/postgres.dart' show TypedValue, Type;

import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/notification_kind.dart';
import 'package:tentura_server/domain/entity/notification_priority.dart';
import 'package:tentura_server/domain/port/attention_channel_delivery_port.dart';

import '../database/tentura_db.dart';
import 'statement_review_delivery_repository.dart';

@Singleton(as: AttentionChannelDeliveryPort)
class AttentionChannelDeliveryRepository
    implements AttentionChannelDeliveryPort {
  const AttentionChannelDeliveryRepository(this._database);

  final TenturaDb _database;

  @override
  Future<List<AttentionChannelDelivery>> claimDue({
    required String workerId,
    required DateTime now,
    required int limit,
  }) async {
    final rows = await _database
        .customSelect(
          // `due` is at most one job per account so the throttle INSERT never
          // proposes duplicate (account_id, channel) keys in one statement
          // (Postgres 21000: ON CONFLICT DO UPDATE cannot affect a row twice)
          // and we never hand off two immediate sends for the same account.
          r'''WITH candidates AS (
  SELECT id, account_id, available_at, created_at
  FROM public.attention_channel_delivery
  WHERE (status = 'pending' AND available_at <= $1::timestamptz)
     OR (status = 'leased' AND lease_until <= $1::timestamptz)
  ORDER BY available_at, created_at, id
  FOR UPDATE SKIP LOCKED
  LIMIT $2
), due AS (
  SELECT DISTINCT ON (account_id) id, account_id
  FROM candidates
  ORDER BY account_id, available_at, created_at, id
), reserved AS (
  INSERT INTO public.attention_channel_throttle (
    account_id, channel, lease_until
  )
  SELECT account_id, 'immediate', $1::timestamptz + interval '1 minute'
  FROM due
  ON CONFLICT (account_id, channel) DO UPDATE
    SET lease_until = EXCLUDED.lease_until
    WHERE attention_channel_throttle.lease_until <= $1::timestamptz
  RETURNING account_id
)
UPDATE public.attention_channel_delivery job
SET status = 'leased', attempts = attempts + 1, lease_owner = $3,
    lease_until = $1::timestamptz + interval '2 minutes'
FROM due, reserved
WHERE job.id = due.id AND reserved.account_id = due.account_id
RETURNING job.id, job.payload::text AS payload''',
          variables: [
            Variable(TypedValue(Type.timestampTz, now.toUtc())),
            Variable(TypedValue(Type.integer, limit)),
            Variable<String>(workerId),
          ],
        )
        .get();
    final jobs = <AttentionChannelDelivery>[];
    for (final row in rows) {
      final id = row.read<String>('id');
      final payload = jsonDecode(row.read<String>('payload')) as Map;
      if (payload['presentationKey'] is! String ||
          payload['presentationPayload'] is! Map) {
        // Rewritten by the pre-m0317 erasure trigger: it can never be
        // delivered, so end it here instead of failing the whole batch.
        await _deadLetterUndeliverable(
          id: id,
          workerId: workerId,
          reason: 'payload has no presentation identity',
        );
        continue;
      }
      jobs.add(AttentionChannelDelivery(id: id, decision: _decision(payload)));
    }
    return jobs;
  }

  Future<void> _deadLetterUndeliverable({
    required String id,
    required String workerId,
    required String reason,
  }) => _database.customStatement(
    r'''
UPDATE public.attention_channel_delivery
SET status = 'dead', dead_lettered_at = now(),
    last_error = $3,
    lease_owner = NULL, lease_until = NULL
WHERE id = $1 AND status = 'leased' AND lease_owner = $2''',
    [id, workerId, reason],
  );

  @override
  Future<bool> authorizeSend({
    required AttentionChannelDelivery job,
    required String workerId,
  }) async {
    final decision = job.decision;
    if (decision.presentationKey != kStatementReviewPresentationKey &&
        decision.presentationKey != kStatementResponsePresentationKey) {
      return true;
    }
    final statements = StatementReviewDeliveryRepository(_database);
    await statements.reconcile([decision.recipientId]);
    if (await statements.isShown(decision.receiptId)) return true;
    await _deadLetterUndeliverable(
      id: job.id,
      workerId: workerId,
      reason: 'statement item is no longer available to its recipient',
    );
    return false;
  }

  @override
  Future<void> markDelivered({required String id, required String workerId}) =>
      _database.customStatement(
        r'''UPDATE public.attention_channel_delivery
SET status = 'delivered', delivered_at = now(), lease_owner = NULL, lease_until = NULL
WHERE id = $1 AND status = 'leased' AND lease_owner = $2''',
        [id, workerId],
      );

  @override
  Future<void> retryOrDeadLetter({
    required String id,
    required String workerId,
    required DateTime now,
    required Object error,
  }) => _database.customStatement(
    r'''UPDATE public.attention_channel_delivery
SET status = CASE WHEN attempts >= 5 THEN 'dead' ELSE 'pending' END,
    available_at = CASE WHEN attempts >= 5 THEN available_at ELSE $3::timestamptz + (attempts * interval '30 seconds') END,
    dead_lettered_at = CASE WHEN attempts >= 5 THEN now() ELSE NULL END,
    last_error = left($4, 1000), lease_owner = NULL, lease_until = NULL
WHERE id = $1 AND status = 'leased' AND lease_owner = $2''',
    [id, workerId, now.toUtc().toIso8601String(), error.toString()],
  );

  AttentionChannelDecision _decision(Map<dynamic, dynamic> value) =>
      AttentionChannelDecision(
        receiptId: value['receiptId']! as String,
        recipientId: value['recipientId']! as String,
        kind: NotificationKind.values.byName(value['kind']! as String),
        priority: NotificationPriority.values.byName(
          value['priority']! as String,
        ),
        title: value['title']! as String,
        body: value['body']! as String,
        actionUrl: value['actionUrl']! as String,
        dedupKey: value['dedupKey']! as String,
        actorUserId: value['actorUserId']! as String,
        reason: value['reason']! as String,
        // Jobs queued before the presentation fields existed, or rewritten by
        // the actor-anonymising trigger, lack both; decoding must not throw
        // here (it would wedge the whole leased batch), so the job fails in
        // the hand-off and is retried or dead-lettered on its own.
        presentationKey: (value['presentationKey'] as String?) ?? '',
        presentationPayload: Map<String, Object?>.from(
          (value['presentationPayload'] as Map?) ?? const <String, Object?>{},
        ),
        beaconId: value['beaconId'] as String?,
        coordinationItemId: value['coordinationItemId'] as String?,
        beaconKind:
            BeaconKind.values.asNameMap()[value['beaconKind']] ??
            BeaconKind.request,
        actorDisplayName: value['actorDisplayName'] as String?,
        forwardHelped: ForwardHelpedContent.fromPayload(
          value['presentationPayload'],
        ),
      );
}
