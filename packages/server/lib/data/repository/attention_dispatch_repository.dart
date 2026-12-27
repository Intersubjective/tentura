import 'dart:convert';

import 'package:drift_postgres/drift_postgres.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:tentura_server/domain/entity/forward_helped_content.dart';
import 'package:tentura_server/domain/entity/notification_category.dart';
import 'package:tentura_server/domain/entity/notification_kind.dart';
import 'package:tentura_server/domain/entity/notification_priority.dart';

import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/attention/attention_policy.dart';
import 'package:tentura_server/domain/port/attention_dispatch_port.dart';

import '../database/tentura_db.dart';

@singleton
class AttentionDispatchRepository implements AttentionDispatchPort {
  AttentionDispatchRepository(this._database, [@ignoreParam Logger? logger])
    : _logger = logger ?? Logger.root;

  final TenturaDb _database;
  final Logger _logger;

  static const _policy = AttentionPolicy();

  /// The recipient's role facts, with the intent's facts filling what the
  /// recipient left empty.
  static AttentionRecipientRoleFacts _effectiveRole(
    AttentionDispatchIntent intent,
    AttentionRecipientSnapshot recipient,
  ) => recipient.role.copyWith(
    beaconId: recipient.role.beaconId ?? intent.beaconId,
    coordinationItemId:
        recipient.role.coordinationItemId ?? intent.coordinationItemId,
    targetEntityId: recipient.role.targetEntityId ?? intent.targetEntityId,
    messageId: recipient.role.messageId ?? intent.messageId,
    actorUserId: recipient.role.actorUserId ?? intent.actorUserId,
  );

  @override
  Future<void> record(AttentionDispatchIntent source) async {
    final intent = source.eventType == AttentionEventType.relayReceived
        ? await _withoutQuietChannels(source)
        : source;
    final occurrenceRow = await _recordOccurrence(
      sourceEventKey: intent.sourceEventKey,
      eventType: intent.eventType.name,
      actorUserId: intent.actorUserId,
      payload: _occurrencePayload(intent),
    );
    if (occurrenceRow == null) return;
    // `occurred_at` is a Postgres `timestamptz`; Drift's `read<DateTime>` would
    // decode it as epoch millis and throw. Parse the string, as the other
    // repositories do — see drift_postgres_timestamptz_bind_inventory_test.
    final occurrenceAt = DateTime.parse(
      occurrenceRow.read<String>('occurred_at'),
    ).toUtc();
    if (intent.recipients.isNotEmpty) {
      final occurrenceId = occurrenceRow.read<String>('id');
      await _recordRecipients(occurrenceId, [
        for (final recipient in intent.recipients)
          {
            'account_id': recipient.recipientId,
            'reasons': recipient.reasons.map((reason) => reason.name).toList(),
            'role_facts': _rolePayload(_effectiveRole(intent, recipient)),
            'collapse_key': recipient.collapseKey ?? intent.collapseKey,
            'channel_eligible': recipient.channelEligible,
          },
      ]);
      await _writeReceipts(intent, occurrenceId);
    }
    logReceiptCreatedTelemetry(
      logger: _logger,
      eventType: intent.eventType,
      recipientCount: intent.recipients.length,
      occurrenceAt: occurrenceAt,
    );
  }

  /// A forward stamped as delivered quietly gets its receipt but no push or
  /// email. The stamp was written with the edge earlier in this transaction.
  Future<AttentionDispatchIntent> _withoutQuietChannels(
    AttentionDispatchIntent intent,
  ) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT recipient_id FROM public.beacon_forward_edge
WHERE beacon_id = $1 AND sender_id = $2 AND cancelled_at IS NULL
  AND quiet_delivery AND recipient_id = ANY($3::text[])
''',
          variables: [
            Variable<String>(intent.beaconId),
            Variable<String>(intent.actorUserId),
            Variable<List<String>>([
              for (final recipient in intent.recipients) recipient.recipientId,
            ], PgTypes.textArray),
          ],
        )
        .get();
    final quiet = {for (final row in rows) row.read<String>('recipient_id')};
    return intent.copyWith(
      recipients: [
        for (final recipient in intent.recipients)
          if (quiet.contains(recipient.recipientId))
            recipient.copyWith(channelEligible: false)
          else
            recipient,
      ],
    );
  }

  /// Carries a private link notice in the merge transaction, with no
  /// channel delivery or Updates card.
  Future<void> recordPersonMerged({
    required String ownerId,
    required String phantomId,
    required String mergeId,
    required String displayName,
    String? linkedDisplayName,
  }) => _recordPersonLink(
    ownerId: ownerId,
    phantomId: phantomId,
    eventType: 'phantomMerged',
    eventId: mergeId,
    presentationKey: 'person_link_merged',
    facts: {
      'mergeId': mergeId,
      'displayName': displayName,
      'linkedDisplayName': ?linkedDisplayName,
    },
  );

  Future<void> recordPersonJoined({
    required String ownerId,
    required String phantomId,
    required String jobId,
    required String userId,
  }) => _recordPersonLink(
    ownerId: ownerId,
    phantomId: phantomId,
    eventType: 'phantomJoined',
    eventId: jobId,
    presentationKey: 'person_link_joined',
    facts: {'userId': userId},
  );

  Future<void> _recordPersonLink({
    required String ownerId,
    required String phantomId,
    required String eventType,
    required String eventId,
    required String presentationKey,
    required Map<String, String> facts,
  }) => _recordPersonalNotice(
    actorUserId: ownerId,
    recipientId: ownerId,
    reason: 'owner',
    eventType: eventType,
    eventId: eventId,
    presentationKey: presentationKey,
    targetEntityId: phantomId,
    payload: {'targetEntityId': phantomId, ...facts},
  );

  Future<void> recordRequestForwardLapsed({
    required String senderId,
    required String recipientId,
    required String pendingForwardId,
  }) => _recordPersonalNotice(
    actorUserId: senderId,
    recipientId: recipientId,
    reason: AttentionRecipientReason.forwardRecipient.name,
    eventType: 'requestForwardLapsed',
    eventId: pendingForwardId,
    presentationKey: kRequestForwardLapsedPresentationKey,
    placement: AttentionPlacement.primary,
    payload: const {'eventType': 'requestForwardLapsed'},
  );

  Future<void> recordRequestForwardOffered({
    required String ownerId,
    required String beaconId,
    required String pendingForwardId,
    required String mergeId,
    required String linkedRecipientId,
    required String displayName,
  }) => _recordPersonalNotice(
    actorUserId: ownerId,
    recipientId: ownerId,
    reason: 'owner',
    eventType: 'requestForwardOffered',
    eventId: '$mergeId:$pendingForwardId',
    presentationKey: kRequestForwardOfferedPresentationKey,
    beaconId: beaconId,
    targetEntityId: pendingForwardId,
    placement: AttentionPlacement.primary,
    payload: {
      'mergeId': mergeId,
      'displayName': displayName,
      'recipientId': linkedRecipientId,
    },
  );

  Future<void> hideRequestForwardOffer({
    required String ownerId,
    required String beaconId,
    required String pendingForwardId,
    required String mergeId,
  }) async {
    // Retain the receipt while removing this merge's prompt from Activity.
    await _database.customUpdate(
      r'''
UPDATE public.notification_outbox
SET placement = 'timeline_only'
WHERE account_id = $1 AND beacon_id = $2 AND target_entity_id = $3
  AND presentation_key = $4 AND presentation_payload->>'mergeId' = $5
  AND placement = 'primary'
''',
      variables: [
        Variable.withString(ownerId),
        Variable.withString(beaconId),
        Variable.withString(pendingForwardId),
        const Variable<String>(kRequestForwardOfferedPresentationKey),
        Variable.withString(mergeId),
      ],
      updateKind: UpdateKind.update,
    );
  }

  /// The one Activity receipt and the one alert of a pending review.
  ///
  /// Neither names the author, the wording or a Request, not even as the
  /// actor: the receipt points at the revision, which is authorized when it is
  /// opened. The occurrence key makes a repeated or concurrent call a no-op.
  Future<void> recordStatementReview({
    required String subjectId,
    required String revisionId,
  }) => _recordStatementItem(
    accountId: subjectId,
    revisionId: revisionId,
    eventType: 'statementReviewRequested',
    presentationKey: kStatementReviewPresentationKey,
    title: 'Ready for review',
    body: 'Something in Activity is waiting for your review',
    link: 'statementReview',
  );

  /// The same for a return note, addressed to the author. It names neither the
  /// subject nor their decision and never carries the note.
  Future<void> recordStatementResponse({
    required String authorId,
    required String revisionId,
  }) => _recordStatementItem(
    accountId: authorId,
    revisionId: revisionId,
    eventType: 'statementResponse',
    presentationKey: kStatementResponsePresentationKey,
    title: 'New response',
    body: 'There is a private message for you in Activity',
    link: 'statementResponse',
  );

  Future<void> _recordStatementItem({
    required String accountId,
    required String revisionId,
    required String eventType,
    required String presentationKey,
    required String title,
    required String body,
    required String link,
  }) async {
    // The kind that is pushed at once, on its own and never by email.
    const kind = NotificationKind.reviewReady;
    final payload = {'eventType': eventType};
    final sourceEventKey = '$eventType:$revisionId';
    final actionUrl = '/#/home/inbox?$link=$revisionId';
    final occurrence = await _recordOccurrence(
      sourceEventKey: sourceEventKey,
      eventType: eventType,
      actorUserId: null,
      payload: payload,
    );
    if (occurrence == null) return;
    final occurrenceId = occurrence.read<String>('id');
    await _recordRecipients(occurrenceId, [
      {
        'account_id': accountId,
        'reasons': [eventType],
        'role_facts': {'targetEntityId': revisionId},
        'collapse_key': sourceEventKey,
        'channel_eligible': true,
      },
    ]);
    final receipts = await _insertReceipts(
      occurrenceId: occurrenceId,
      sourceEventKey: sourceEventKey,
      actorUserId: null,
      kind: kind,
      title: title,
      body: body,
      actionUrl: actionUrl,
      placement: AttentionPlacement.primary,
      rows: [
        {
          'account_id': accountId,
          'category': categoryOf(kind).name,
          'dedup_key': sourceEventKey,
          'destination_kind': AttentionDestinationKind.safeTerminal.wireName,
          'target_entity_id': revisionId,
          'presentation_key': presentationKey,
          'presentation_payload': payload,
          'suppression_class': AttentionSuppressionClass.standard.name,
          'access_policy': AttentionAccessPolicy.recipientSafe.wireName,
          'requires_action': false,
        },
      ],
    );
    final receiptId = receipts.single.read<String>('id');
    await _queueDeliveries(occurrenceId, [
      {
        'account_id': accountId,
        'receipt_id': receiptId,
        'collapse_key': sourceEventKey,
        'payload': _decisionPayload(
          AttentionChannelDecision(
            receiptId: receiptId,
            recipientId: accountId,
            kind: kind,
            priority: NotificationPriority.normal,
            title: title,
            body: body,
            actionUrl: actionUrl,
            dedupKey: sourceEventKey,
            actorUserId: '',
            reason: eventType,
            presentationKey: presentationKey,
            presentationPayload: payload,
          ),
        ),
      },
    ]);
  }

  /// The Activity receipt of a feedback prompt. It is optional, so nothing is
  /// queued for push or email. Who it is about is read when it is shown.
  Future<void> recordFeedbackPrompt({
    required String accountId,
    required String promptId,
  }) => _recordPersonalNotice(
    actorUserId: null,
    recipientId: accountId,
    reason: 'participant',
    eventType: 'feedbackPrompt',
    eventId: promptId,
    presentationKey: kFeedbackPromptPresentationKey,
    targetEntityId: promptId,
    placement: AttentionPlacement.primary,
    title: 'Give feedback',
    body: 'What did they help with?',
    payload: const {'eventType': 'feedbackPrompt'},
  );

  Future<void> _recordPersonalNotice({
    required String? actorUserId,
    required String recipientId,
    required String reason,
    required String eventType,
    required String eventId,
    required String presentationKey,
    required Map<String, Object?> payload,
    String? beaconId,
    String? targetEntityId,
    AttentionPlacement placement = AttentionPlacement.timelineOnly,
    String title = '',
    String body = '',
  }) async {
    final sourceEventKey = '$eventType:$eventId';
    final occurrence = await _recordOccurrence(
      sourceEventKey: sourceEventKey,
      eventType: eventType,
      actorUserId: actorUserId,
      payload: payload,
    );
    if (occurrence == null) return;
    final occurrenceId = occurrence.read<String>('id');
    await _recordRecipients(occurrenceId, [
      {
        'account_id': recipientId,
        'reasons': [reason],
        'role_facts': {'targetEntityId': ?targetEntityId},
        'collapse_key': sourceEventKey,
        'channel_eligible': false,
      },
    ]);
    await _insertReceipts(
      occurrenceId: occurrenceId,
      sourceEventKey: sourceEventKey,
      actorUserId: actorUserId,
      kind: NotificationKind.coordinationChanged,
      title: title,
      body: body,
      beaconId: beaconId,
      placement: placement,
      rows: [
        {
          'account_id': recipientId,
          'category': NotificationCategory.connections.name,
          'dedup_key': sourceEventKey,
          'destination_kind':
              (beaconId == null
                      ? AttentionDestinationKind.safeTerminal
                      : AttentionDestinationKind.beacon)
                  .wireName,
          'target_entity_id': ?targetEntityId,
          'presentation_key': presentationKey,
          'presentation_payload': payload,
          'suppression_class': AttentionSuppressionClass.standard.name,
          'access_policy':
              (beaconId == null
                      ? AttentionAccessPolicy.recipientSafe
                      : AttentionAccessPolicy.beaconContent)
                  .wireName,
          'requires_action': false,
        },
      ],
    );
  }

  Future<QueryRow?> _recordOccurrence({
    required String sourceEventKey,
    required String eventType,
    required String? actorUserId,
    required Map<String, Object?> payload,
  }) async {
    final immutablePayload = jsonEncode(payload);
    final occurrence = await _database
        .customSelect(
          r'''INSERT INTO public.attention_occurrence (
  source_event_key, event_type, actor_user_id, immutable_payload
) VALUES ($1, $2, $3, $4::jsonb)
ON CONFLICT (source_event_key) DO NOTHING
RETURNING id, occurred_at''',
          variables: [
            Variable<String>(sourceEventKey),
            Variable<String>(eventType),
            Variable<String>(actorUserId),
            Variable<String>(immutablePayload),
          ],
        )
        .get();
    // The unique source identity is the transaction-level idempotency guard.
    // A reused key with different source facts is a producer bug, not a no-op.
    // Idempotency equality = {source_event_key, event_type, actor_user_id,
    // immutable_payload} at the occurrence grain (CR-9): a replay must match
    // all four, not just the key and payload.
    if (occurrence.isEmpty) {
      final matching = await _database
          .customSelect(
            r'''SELECT id FROM public.attention_occurrence
WHERE source_event_key = $1 AND immutable_payload = $2::jsonb
  AND event_type = $3 AND actor_user_id IS NOT DISTINCT FROM $4''',
            variables: [
              Variable<String>(sourceEventKey),
              Variable<String>(immutablePayload),
              Variable<String>(eventType),
              Variable<String>(actorUserId),
            ],
          )
          .get();
      if (matching.isEmpty) {
        throw StateError(
          'Attention source_event_key was reused with different immutable facts: '
          '$sourceEventKey',
        );
      }
      return null;
    }
    return occurrence.single;
  }

  // One statement for the whole recipient snapshot set.
  Future<void> _recordRecipients(
    String occurrenceId,
    List<Map<String, Object?>> recipients,
  ) => _database.customStatement(
    r'''
INSERT INTO public.attention_occurrence_recipient (
  occurrence_id, account_id, reasons, role_facts, collapse_key, channel_eligible
)
SELECT $1, r.account_id, r.reasons, r.role_facts, r.collapse_key,
       r.channel_eligible
FROM jsonb_to_recordset($2::jsonb) AS r(
  account_id text, reasons jsonb, role_facts jsonb, collapse_key text,
  channel_eligible boolean
)''',
    [occurrenceId, jsonEncode(recipients)],
  );

  /// Writes every recipient's receipt and channel delivery job in a fixed
  /// number of statements.
  Future<void> _writeReceipts(
    AttentionDispatchIntent intent,
    String occurrenceId,
  ) async {
    final receipts = [
      for (final recipient in intent.recipients) _receiptFor(intent, recipient),
    ];
    // Every statement below covers the whole recipient set: the cost of a
    // dispatch may not grow with the number of people it reaches.
    //
    // U05c — obligation identity. An obligation receipt names the *task* it
    // is about (`logical_task_key`, stable across renewals) and which
    // generation of that task it is. Optional receipts leave both NULL;
    // m0178's `notification_outbox__logical_task_chk` enforces that pairing.
    //
    // A *semantic renewal* — the same unresolved task asked again — must
    // supersede its predecessor here, in the caller's transaction, so the
    // two generations never coexist as live obligations and a rollback of
    // the source mutation takes the supersede with it. The database holds
    // the line either way: m0178's partial UNIQUE
    // `notification_outbox__live_logical_task` rejects a second live row
    // for one task, so a writer that forgets to supersede fails loudly.
    //
    // A *delivery retry* reaches neither statement: a replayed
    // `source_event_key` returns at the occurrence dedup above, and a
    // channel retry only touches `attention_channel_delivery`. Neither
    // bumps a generation.
    //
    // Legacy obligations written before U05c carry a NULL
    // `logical_task_key`; the partial index ignores NULL keys, so they
    // neither block nor get superseded by this. They gain keys at U18's
    // cutover, not here — backfilling them now would have to guess which
    // generation a row belonged to.
    final previousGenerations = <(String, String), int>{};
    final taskReceipts = receipts.where((r) => r.logicalTaskKey != null);
    if (taskReceipts.isNotEmpty) {
      final superseded = await _database
          .customSelect(
            r'''
UPDATE public.notification_outbox o
SET settlement_kind = 'superseded', settled_at = now()
FROM jsonb_to_recordset($1::jsonb) AS t(account_id text, logical_task_key text)
WHERE o.account_id = t.account_id
  AND o.logical_task_key = t.logical_task_key
  AND o.requires_action
  AND o.settlement_kind IS NULL
RETURNING o.account_id, o.logical_task_key, o.lifecycle_generation
''',
            variables: [
              Variable<String>(
                jsonEncode([
                  for (final receipt in taskReceipts)
                    {
                      'account_id': receipt.recipientId,
                      'logical_task_key': receipt.logicalTaskKey,
                    },
                ]),
              ),
            ],
          )
          .get();
      for (final row in superseded) {
        final key = (
          row.read<String>('account_id'),
          row.read<String>('logical_task_key'),
        );
        final generation = row.readNullable<int>('lifecycle_generation') ?? 0;
        final known = previousGenerations[key] ?? 0;
        previousGenerations[key] = generation > known ? generation : known;
      }
    }
    final inserted = await _insertReceipts(
      occurrenceId: occurrenceId,
      sourceEventKey: intent.sourceEventKey,
      actorUserId: intent.actorUserId,
      kind: intent.kind,
      priority: intent.priority,
      title: intent.title,
      body: intent.body,
      actionUrl: intent.actionUrl,
      beaconId: intent.beaconId,
      coordinationItemId: intent.coordinationItemId,
      placement: _policy.placement(intent.eventType),
      isForwardHelped: intent.eventType == AttentionEventType.forwardHelped,
      rows: [
        for (final receipt in receipts)
          {
            'account_id': receipt.recipientId,
            'category': receipt.projection.category.name,
            'dedup_key': receipt.dedupKey,
            'destination_kind': receipt.projection.destination.kind.wireName,
            'target_entity_id': receipt.projection.destination.targetEntityId,
            'presentation_key': receipt.projection.presentationKey,
            'presentation_payload': receipt.projection.presentationPayload,
            'in_app_preference_class':
                receipt.projection.inAppPreferenceClass?.wireName,
            'suppression_class': receipt.projection.suppressionClass.name,
            'access_policy': receipt.projection.accessPolicy.wireName,
            'requires_action': receipt.projection.requiresAction,
            'attention_thread_key': receipt.projection.attentionThreadKey,
            'logical_task_key': receipt.logicalTaskKey,
            'lifecycle_generation': receipt.logicalTaskKey == null
                ? null
                : (previousGenerations[(
                            receipt.recipientId,
                            receipt.logicalTaskKey!,
                          )] ??
                          0) +
                      1,
          },
      ],
    );
    final receiptIds = {
      for (final row in inserted)
        row.read<String>('account_id'): row.read<String>('id'),
    };

    // U05b — channel deliveries collapse independently of receipt identity.
    //
    // Apart from forward gratitude, receipts are one per occurrence. Push and
    // email must not be: a family of events sharing a collapse key is one
    // notification, and sending it twice is the user-visible defect that a
    // receipt-row count cannot see. So a new job coalesces into the
    // account's existing **pending** job for the same collapse family
    // instead of queueing a second send.
    //
    // The key is `attention_occurrence_recipient.collapse_key` — the one
    // that already exists, at the same `(occurrence_id, account_id)` grain
    // a delivery job has. Nothing is denormalised onto the delivery table;
    // m0180 adds the index that makes the join cheap.
    //
    // The coalesced job is repointed at the newest receipt and carries the
    // newest copy, so the `receiptId` the notification hands back always
    // resolves to a receipt that exists and has just been written — an
    // older sibling may have been cleared or settled by the time the worker
    // runs.
    //
    // Only `pending` is collapsed into. A `leased` send is already on its
    // way out and a `delivered`/`dead` one has left, so absorbing a later
    // event into either would drop a notification outright.
    //
    // Not atomic against a concurrent dispatch in the same family: two
    // transactions that both see no pending job both insert one. That is
    // the pre-existing behaviour for simultaneous events and is bounded by
    // `claimDue`'s per-account throttle; it is not made worse here.
    final deliveries = [
      for (var i = 0; i < intent.recipients.length; i++)
        if (intent.recipients[i].channelEligible)
          {
            'account_id': receipts[i].recipientId,
            'receipt_id': receiptIds[receipts[i].recipientId],
            'collapse_key': receipts[i].collapseKey,
            'payload': _decisionPayload(
              AttentionChannelDecision(
                receiptId: receiptIds[receipts[i].recipientId]!,
                recipientId: receipts[i].recipientId,
                kind: intent.kind,
                priority: intent.priority,
                title: intent.title,
                body: intent.body,
                actionUrl: intent.actionUrl,
                dedupKey: receipts[i].dedupKey,
                actorUserId: intent.actorUserId ?? '',
                reason: intent.recipients[i].reasons
                    .map((reason) => reason.name)
                    .join(','),
                beaconId: intent.beaconId,
                coordinationItemId: intent.coordinationItemId,
                beaconKind: intent.beaconKind,
                actorDisplayName: intent.actorDisplayName,
                presentationKey: receipts[i].projection.presentationKey,
                presentationPayload: receipts[i].projection.presentationPayload,
                forwardHelped: ForwardHelpedContent.fromPayload(
                  receipts[i].projection.presentationPayload,
                ),
              ),
            ),
          },
    ];
    if (deliveries.isNotEmpty) await _queueDeliveries(occurrenceId, deliveries);
  }

  Future<void> _queueDeliveries(
    String occurrenceId,
    List<Map<String, Object?>> deliveries,
  ) => _database.customStatement(
    r'''WITH incoming AS (
  SELECT d.account_id, d.receipt_id, d.collapse_key, d.payload
  FROM jsonb_to_recordset($2::jsonb) AS d(
    account_id text, receipt_id text, collapse_key text, payload jsonb
  )
), target AS (
  SELECT incoming.*, pending.id AS job_id
  FROM incoming
  LEFT JOIN LATERAL (
    SELECT job.id
    FROM public.attention_channel_delivery job
    JOIN public.attention_occurrence_recipient recipient
      ON recipient.occurrence_id = job.occurrence_id
     AND recipient.account_id = job.account_id
    WHERE job.account_id = incoming.account_id
      AND job.status = 'pending'
      AND recipient.collapse_key = incoming.collapse_key
    ORDER BY job.created_at DESC, job.id DESC
    LIMIT 1
  ) pending ON true
), collapsed AS (
  UPDATE public.attention_channel_delivery job
  SET occurrence_id = $1, receipt_id = target.receipt_id,
      payload = target.payload
  FROM target
  WHERE job.id = target.job_id
  RETURNING job.id
)
INSERT INTO public.attention_channel_delivery (
  occurrence_id, receipt_id, account_id, payload
)
SELECT $1, target.receipt_id, target.account_id, target.payload
FROM target
WHERE target.job_id IS NULL''',
    [occurrenceId, jsonEncode(deliveries)],
  );

  Future<List<QueryRow>> _insertReceipts({
    required String occurrenceId,
    required String sourceEventKey,
    required String? actorUserId,
    required NotificationKind kind,
    required AttentionPlacement placement,
    required List<Map<String, Object?>> rows,
    NotificationPriority priority = NotificationPriority.normal,
    String title = '',
    String body = '',
    String actionUrl = '',
    String? beaconId,
    String? coordinationItemId,
    bool isForwardHelped = false,
  }) {
    // Most receipts retain their occurrence identity. Forward gratitude is
    // explicitly one evolving item per (Request, forwarder); the immutable
    // occurrences and recipient snapshots still retain every accepted helper.
    final peopleCount = isForwardHelped
        ? r'''
(
      SELECT count(DISTINCT o.immutable_payload->>'targetEntityId')::int
      FROM public.attention_occurrence_recipient recipient
      JOIN public.attention_occurrence o ON o.id = recipient.occurrence_id
      WHERE recipient.account_id = r.account_id
        AND o.event_type = 'forwardHelped'
        AND o.immutable_payload->>'beaconId' = $6
    )'''
        : '1';
    final receiptTitle = isForwardHelped
        ? r'''
CASE WHEN r.people_count > 1
      THEN 'Your forward helped ' || r.people_count::text || ' people'
      ELSE $3 END'''
        : r'$3';
    final merge = isForwardHelped
        ? '''
ON CONFLICT (beacon_id, account_id) WHERE presentation_key = 'forward_helped'
DO UPDATE SET title = EXCLUDED.title, body = EXCLUDED.body,
  presentation_payload = EXCLUDED.presentation_payload,
  collapsed_count = EXCLUDED.collapsed_count,
  seen_at = NULL, cleared_at = NULL, clear_reason = NULL,
  cleared_by_operation_id = NULL, emailed_at = NULL
'''
        : '';
    return _database
        .customSelect(
          '''
WITH incoming AS (
  SELECT r.*, $peopleCount AS people_count
  FROM jsonb_to_recordset(\$12::jsonb) AS r(
    account_id text, category text, dedup_key text, destination_kind text,
    target_entity_id text, presentation_key text, presentation_payload jsonb,
    in_app_preference_class text, suppression_class text, access_policy text,
    requires_action boolean, attention_thread_key text, logical_task_key text,
    lifecycle_generation integer
  )
)
INSERT INTO public.notification_outbox (
  id, account_id, category, kind, priority,
  title, body, action_url, dedup_key,
  beacon_id, coordination_item_id, actor_user_id,
  source_event_key, occurrence_id, destination_kind, target_entity_id,
  presentation_key, presentation_payload,
  in_app_preference_class, suppression_class, access_policy,
  requires_action, attention_thread_key,
  logical_task_key, lifecycle_generation,
  placement, collapsed_count
)
SELECT
  gen_random_uuid()::text, r.account_id, r.category, \$1, \$2,
  $receiptTitle, \$4, \$5, r.dedup_key,
  \$6, \$7, \$8,
  \$9, \$10, r.destination_kind, r.target_entity_id,
  r.presentation_key, r.presentation_payload,
  r.in_app_preference_class, r.suppression_class, r.access_policy,
  r.requires_action, r.attention_thread_key,
  r.logical_task_key, r.lifecycle_generation,
  \$11, r.people_count
FROM incoming r
$merge
RETURNING id, account_id
''',
          variables: [
            Variable<String>(kind.name),
            Variable<String>(priority.name),
            Variable<String>(title),
            Variable<String>(body),
            Variable<String>(actionUrl),
            Variable<String>(beaconId),
            Variable<String>(coordinationItemId),
            Variable<String>(actorUserId),
            Variable<String>(sourceEventKey),
            Variable<String>(occurrenceId),
            Variable<String>(placement.wireName),
            Variable<String>(jsonEncode(rows)),
          ],
        )
        .get();
  }

  /// What one recipient's receipt is made of: the projection, the dedup key
  /// and the obligation's logical task key.
  ({
    String recipientId,
    AttentionReceiptProjection projection,
    String collapseKey,
    String dedupKey,
    String? logicalTaskKey,
  })
  _receiptFor(
    AttentionDispatchIntent intent,
    AttentionRecipientSnapshot recipient,
  ) {
    final role = _effectiveRole(intent, recipient);
    final projection = _policy.project(
      eventType: intent.eventType,
      recipientId: recipient.recipientId,
      recipientReasons: recipient.reasons,
      role: role,
      actorDisplayName: intent.actorDisplayName,
      beaconKind: intent.beaconKind,
    );
    final collapseKey = recipient.collapseKey ?? intent.collapseKey;
    return (
      recipientId: recipient.recipientId,
      projection: projection,
      collapseKey: collapseKey,
      dedupKey: '${recipient.recipientId}|attention-v1|$collapseKey',
      logicalTaskKey: _policy.logicalTaskKey(
        eventType: intent.eventType,
        recipientId: recipient.recipientId,
        recipientReasons: recipient.reasons,
        role: role,
      ),
    );
  }

  @visibleForTesting
  static void logReceiptCreatedTelemetry({
    required Logger logger,
    required AttentionEventType eventType,
    required int recipientCount,
    required DateTime occurrenceAt,
  }) {
    logger.info(
      formatReceiptCreatedTelemetry(
        eventType: eventType,
        recipientCount: recipientCount,
        occurrenceAt: occurrenceAt,
      ),
    );
  }

  @visibleForTesting
  static String formatReceiptCreatedTelemetry({
    required AttentionEventType eventType,
    required int recipientCount,
    required DateTime occurrenceAt,
  }) =>
      '[AttentionDispatch] attention_event=receipt_created '
      'event_type=${eventType.name} recipients=$recipientCount '
      'occurrence_at=${occurrenceAt.toUtc().toIso8601String()}';

  Map<String, Object?> _occurrencePayload(AttentionDispatchIntent intent) => {
    'kind': intent.kind.name,
    'priority': intent.priority.name,
    'title': intent.title,
    'body': intent.body,
    'actionUrl': intent.actionUrl,
    'beaconId': intent.beaconId,
    'coordinationItemId': intent.coordinationItemId,
    'targetEntityId': intent.targetEntityId,
    'messageId': intent.messageId,
  };

  Map<String, Object?> _rolePayload(AttentionRecipientRoleFacts role) => {
    'canReadBeaconContent': role.canReadBeaconContent,
    'beaconId': role.beaconId,
    'coordinationItemId': role.coordinationItemId,
    'targetEntityId': role.targetEntityId,
    'messageId': role.messageId,
    'actorUserId': role.actorUserId,
    'beaconTitle': role.beaconTitle,
    'trustDirection': role.trustDirection,
    'inviteOrigin': role.inviteOrigin,
    'lapsedRequestTitle': ?role.lapsedRequestTitle,
    'excerpt': role.excerpt,
    'toStatus': role.toStatus,
    'withdrawReason': role.withdrawReason,
    'leftDiscussion': role.leftDiscussion,
    'nextStepMentionsActor': role.nextStepMentionsActor,
    'accepted': ?role.accepted,
    'withUserId': ?role.withUserId,
    if (role.forwardHelped case final helped?)
      'forwardHelped': helped.toPayload(),
  };

  Map<String, Object?> _decisionPayload(AttentionChannelDecision decision) => {
    'receiptId': decision.receiptId,
    'recipientId': decision.recipientId,
    'kind': decision.kind.name,
    'priority': decision.priority.name,
    'title': decision.title,
    'body': decision.body,
    'actionUrl': decision.actionUrl,
    'dedupKey': decision.dedupKey,
    'actorUserId': decision.actorUserId,
    'reason': decision.reason,
    'beaconId': decision.beaconId,
    'coordinationItemId': decision.coordinationItemId,
    'beaconKind': decision.beaconKind.name,
    'actorDisplayName': decision.actorDisplayName,
    'presentationKey': decision.presentationKey,
    'presentationPayload': decision.presentationPayload,
  };
}

@module
abstract class AttentionDispatchBindings {
  @singleton
  AttentionDispatchPort dispatchPort(AttentionDispatchRepository repository) =>
      repository;
}
