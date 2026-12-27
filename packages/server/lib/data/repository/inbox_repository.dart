import 'package:drift_postgres/drift_postgres.dart';
import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/entity/inbox_item_entity.dart';
import 'package:tentura_server/domain/port/inbox_repository_port.dart';

import '../database/query_row_timestamp.dart';
import '../database/tentura_db.dart';
import 'statement_review_delivery_repository.dart';

@Injectable(
  as: InboxRepositoryPort,
  env: [Environment.dev, Environment.prod],
  order: 1,
)
class InboxRepository implements InboxRepositoryPort {
  const InboxRepository(this._database);

  final TenturaDb _database;

  /// Forwarded Requests and, outside a [context], pending statement reviews and
  /// return notes.
  @override
  Future<List<InboxItemEntity>> fetchByUserId(
    String userId, {
    String? context,
    int limit = 50,
    int offset = 0,
  }) async {
    if (context != null) {
      return _fetchRequests(userId, context, limit: limit, offset: offset);
    }
    // Each kind can fill the whole page, so merge before skipping to it.
    final items = [
      ...await _fetchStatementItems(userId),
      ...await _fetchRequests(userId, null, limit: offset + limit, offset: 0),
    ]..sort((a, b) => b.latestForwardAt.compareTo(a.latestForwardAt));
    return items.skip(offset).take(limit).toList();
  }

  Future<List<InboxItemEntity>> _fetchStatementItems(String userId) async {
    await StatementReviewDeliveryRepository(_database).reconcile([userId]);
    final rows = await _database
        .customSelect(
          '''
SELECT (visible.receipt).presentation_key AS presentation_key,
       (visible.receipt).target_entity_id AS revision_id,
       (visible.receipt).created_at AS created_at
FROM public.visible_attention_receipts(\$1) visible
WHERE (visible.receipt).presentation_key IN (
  '$kStatementReviewPresentationKey', '$kStatementResponsePresentationKey'
)
''',
          variables: [Variable<String>(userId)],
        )
        .get();
    return [
      for (final row in rows)
        if (row.read<String>('presentation_key') ==
            kStatementReviewPresentationKey)
          InboxItemEntity(
            userId: userId,
            reviewRevisionId: row.read<String>('revision_id'),
            latestForwardAt: readRowTimestamp(row, 'created_at')!,
          )
        else
          InboxItemEntity(
            userId: userId,
            responseRevisionId: row.read<String>('revision_id'),
            latestForwardAt: readRowTimestamp(row, 'created_at')!,
          ),
    ];
  }

  Future<List<InboxItemEntity>> _fetchRequests(
    String userId,
    String? context, {
    required int limit,
    required int offset,
  }) => _database.managers.inboxItems
      .filter(
        context == null
            ? (e) => e.userId.id(userId)
            : (e) => e.userId.id(userId) & e.context.equals(context),
      )
      .orderBy((e) => e.latestForwardAt.desc())
      .get(limit: limit, offset: offset)
      .then((rows) => rows.map(_toEntity).toList());

  /// Involvement statuses for a whole candidate list, in one set-based read.
  Future<List<InboxItemEntity>> fetchInvolvementByBeaconIds(
    Iterable<String> beaconIds,
  ) => _database.managers.inboxItems
      .filter((e) => e.beaconId.id.isIn(beaconIds) & e.status.isIn([1, 2]))
      .orderBy((e) => e.userId.id.asc())
      .get()
      .then((rows) => rows.map(_toEntity).toList());

  /// User ids who rejected this beacon (inbox_item.status == 2), any context.
  @override
  Future<List<String>> fetchRejectedUserIdsByBeacon(String beaconId) =>
      _database.managers.inboxItems
          .filter(
            (e) => e.beaconId.id(beaconId) & e.status.equals(2),
          )
          .orderBy((e) => e.userId.id.asc())
          .get()
          .then((rows) => rows.map((r) => r.userId).toList());

  /// User ids watching this beacon (`status == 1`), any context.
  @override
  Future<List<String>> fetchWatchingUserIdsByBeacon(String beaconId) =>
      _database.managers.inboxItems
          .filter(
            (e) => e.beaconId.id(beaconId) & e.status.equals(1),
          )
          .orderBy((e) => e.userId.id.asc())
          .get()
          .then((rows) => rows.map((r) => r.userId).toList());

  /// After forward: sender moves to watching when they have no active help offer.
  /// Preserves existing `forward_count` and note preview on conflict.
  /// After withdraw when the beacon is not OPEN: passive tombstone, not Watching.
  @override
  Future<void> applyTombstoneAfterWithdraw({
    required String userId,
    required String beaconId,
  }) async {
    await _database
        .customSelect(
          r'SELECT inbox_item_apply_tombstone_after_withdraw($1, $2)',
          variables: [
            Variable<String>(userId),
            Variable<String>(beaconId),
          ],
        )
        .getSingle();
  }

  @override
  Future<void> upsertWatchingForSender({
    required String senderId,
    required String beaconId,
    String? context,

    /// When true (forward path), bumps `latest_forward_at` to now so the row
    /// sorts like fresh activity. When false (withdraw→watching on OPEN),
    /// does **not** touch `latest_forward_at` on conflict (avoids false
    /// "new forward" signals); on insert uses epoch so ordering stays stable
    /// without implying a recipient forward.
    bool touchForwardOrdering = true,
  }) async {
    final now = PgDateTime(DateTime.timestamp());
    final insertLatest = touchForwardOrdering
        ? now
        : PgDateTime(DateTime.utc(1970));
    await _database
        .into(_database.inboxItems)
        .insert(
          InboxItemsCompanion.insert(
            userId: senderId,
            beaconId: beaconId,
            context: Value(context),
            status: const Value(1),
            forwardCount: const Value(0),
            latestForwardAt: Value(insertLatest),
            latestNotePreview: const Value(''),
            rejectionMessage: const Value(''),
          ),
          onConflict: DoUpdate(
            (_) => touchForwardOrdering
                ? InboxItemsCompanion(
                    status: const Value(1),
                    rejectionMessage: const Value(''),
                    latestForwardAt: Value(now),
                    context: context != null
                        ? Value(context)
                        : const Value.absent(),
                  )
                : InboxItemsCompanion(
                    status: const Value(1),
                    rejectionMessage: const Value(''),
                    context: context != null
                        ? Value(context)
                        : const Value.absent(),
                  ),
          ),
        );
  }

  @override
  Future<void> ensureRowForHelper({
    required String userId,
    required String beaconId,
  }) => _database
      .into(_database.inboxItems)
      .insert(
        InboxItemsCompanion.insert(
          userId: userId,
          beaconId: beaconId,
          status: const Value(1),
          forwardCount: const Value(0),
          latestForwardAt: Value(PgDateTime(DateTime.utc(1970))),
          latestNotePreview: const Value(''),
          rejectionMessage: const Value(''),
        ),
        onConflict: DoNothing(),
      );

  @override
  Future<int?> lockStatus({
    required String userId,
    required String beaconId,
  }) => _database
      .customSelect(
        'SELECT status FROM public.inbox_item '
        r'WHERE user_id = $1 AND beacon_id = $2 FOR UPDATE',
        variables: [Variable<String>(userId), Variable<String>(beaconId)],
      )
      .getSingleOrNull()
      .then((row) => row?.read<int>('status'));

  @override
  Future<void> setStatus({
    required String userId,
    required String beaconId,
    required int status,
    required String rejectionMessage,
  }) => _database.managers.inboxItems
      .filter(
        (e) => e.userId.id(userId) & e.beaconId.id(beaconId),
      )
      .update(
        (o) => o(
          status: Value(status),
          rejectionMessage: Value(rejectionMessage),
        ),
      );

  @override
  Future<void> repinForAuthorInvite({
    required String userId,
    required String beaconId,
  }) => _database.customUpdate(
    r'''
UPDATE public.inbox_item
SET status = 0,
    rejection_message = '',
    tombstone_dismissed_at = NULL
WHERE user_id = $1
  AND beacon_id = $2
  AND status NOT IN (3, 4)
  AND (status <> 0 OR tombstone_dismissed_at IS NOT NULL)
''',
    variables: [Variable.withString(userId), Variable.withString(beaconId)],
    updates: {_database.inboxItems},
  );

  @override
  Future<void> markForwardCancelledForRecipient({
    required String beaconId,
    required String recipientId,
  }) => _database.withJoinedTransaction(() async {
    await _database.customStatement(
      r"SELECT set_config('tentura.allow_inbox_tombstone_transition', '1', true)",
    );
    await _database.managers.inboxItems
        .filter(
          (e) =>
              e.userId.id(recipientId) &
              e.beaconId.id(beaconId) &
              e.status.equals(0),
        )
        .update(
          (o) => o(
            status: const Value(3),
            beforeResponseTerminalAt: Value(
              PgDateTime(DateTime.timestamp()),
            ),
          ),
        );
  });

  static InboxItemEntity _toEntity(InboxItem row) => InboxItemEntity(
    userId: row.userId,
    beaconId: row.beaconId,
    context: row.context,
    forwardCount: row.forwardCount,
    latestForwardAt: row.latestForwardAt.dateTime,
    latestNotePreview: row.latestNotePreview,
    status: row.status,
    rejectionMessage: row.rejectionMessage,
  );
}
