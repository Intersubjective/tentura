import 'package:drift_postgres/drift_postgres.dart';
import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/contact_outcome.dart';
import 'package:tentura_server/domain/entity/forward_batch_create_result.dart';
import 'package:tentura_server/domain/entity/forward_edge_created.dart';
import 'package:tentura_server/domain/entity/author_invite.dart';
import 'package:tentura_server/domain/entity/forward_edge_entity.dart';
import 'package:tentura_server/domain/entity/forward_tree_edge.dart';
import 'package:tentura_server/domain/entity/help_offer_admission_event.dart';
import 'package:tentura_server/domain/entity/help_path_node.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/forward_edge_repository_port.dart';

import '../database/tentura_db.dart';
import 'closure_repository.dart';
import 'forward_full_chain_sql.dart';
import 'post_availability_sql.dart';
import 'quiet_forward_sql.dart';

@Injectable(
  as: ForwardEdgeRepositoryPort,
  env: [Environment.dev, Environment.prod],
  order: 1,
)
class ForwardEdgeRepository implements ForwardEdgeRepositoryPort {
  const ForwardEdgeRepository(this._database);

  final TenturaDb _database;

  @override
  Future<ForwardEdgeEntity?> fetchById(String edgeId) => _database
      .managers
      .beaconForwardEdges
      .filter((e) => e.id.equals(edgeId))
      .getSingleOrNull()
      .then((row) => row == null ? null : _toEntity(row));

  @override
  Future<bool> existsWithParent(String parentEdgeId) => _database
      .managers
      .beaconForwardEdges
      .filter((e) => e.parentEdgeId.id(parentEdgeId))
      .exists();

  @override
  Future<void> cancel(String edgeId, String senderId) async {
    await _database.customUpdate(
      r'''
UPDATE public.beacon_forward_edge SET cancelled_at = now(),
  preapproval_revoked_at = CASE WHEN preapproved_at IS NOT NULL AND preapproval_consumed_at IS NULL
    THEN coalesce(preapproval_revoked_at, now()) END
WHERE id = $1 AND sender_id = $2 AND cancelled_at IS NULL AND recipient_read_at IS NULL
''',
      variables: [Variable.withString(edgeId), Variable.withString(senderId)],
      updates: {_database.beaconForwardEdges},
    );
  }

  @override
  Future<void> updateNote(String edgeId, String senderId, String note) =>
      _database.managers.beaconForwardEdges
          .filter(
            (e) =>
                e.id.equals(edgeId) &
                e.senderId.id(senderId) &
                e.cancelledAt.isNull(),
          )
          .update((o) => o(note: Value(note)));

  @override
  Future<void> markAsRead(String edgeId, String recipientId) => _database
      .managers
      .beaconForwardEdges
      .filter(
        (e) =>
            e.id.equals(edgeId) &
            e.recipientId.id(recipientId) &
            e.recipientReadAt.isNull() &
            e.cancelledAt.isNull(),
      )
      .update(
        (o) => o(
          recipientReadAt: Value(PgDateTime(DateTime.timestamp())),
        ),
      );

  @override
  Future<void> create({
    required String beaconId,
    required String senderId,
    required String recipientId,
    required String note,
    String? context,
    String? parentEdgeId,
    String? batchId,
  }) => _database.withMutatingUser(senderId, () async {
    await _insertActiveEdge(
      beaconId: beaconId,
      senderId: senderId,
      recipientId: recipientId,
      note: note,
      context: context,
      parentEdgeId: parentEdgeId,
      batchId: batchId,
    );
  });

  /// Inserts one batch of forward edges atomically.
  ///
  /// Recipient ids are deduplicated in first-request order. The beacon row
  /// is locked before per-recipient availability locks, taken in sorted order.
  /// Each insert is conditional on the recipient not being availability-paused
  /// (`resume_on` strictly after today's UTC calendar date). Active-edge dedup
  /// is separate and is reported as already forwarded, not as an availability
  /// skip.
  ///
  /// [onAfterEdgesInserted] runs inside the same transaction when at least one
  /// edge is inserted (e.g. sender inbox → watching when not committed).
  @override
  Future<ForwardBatchCreateResult> createBatch({
    required String beaconId,
    required String senderId,
    required List<String> recipientIds,
    required String batchId,
    required String Function(String recipientId) noteForRecipient,
    String? context,
    String? parentEdgeId,
    Future<void> Function()? onAfterEdgesInserted,
    bool Function(String recipientId)? authorInviteWarmFor,
  }) => _database.withMutatingUser(senderId, () async {
    final seen = <String>{};
    final orderedUniqueRecipients = <String>[];
    for (final recipientId in recipientIds) {
      if (seen.add(recipientId)) {
        orderedUniqueRecipients.add(recipientId);
      }
    }

    final lockOrder = orderedUniqueRecipients.toList()..sort();
    if (lockOrder.isNotEmpty) {
      // The insert updates beacon activity. Lock the beacon for that write
      // before availability, in the same order as saved-forward delivery.
      await _database.customStatement(
        r'SELECT 1 FROM public.beacon WHERE id = $1 FOR NO KEY UPDATE',
        [beaconId],
      );
    }
    await _acquireAvailabilityLocks(lockOrder);

    final edgeIds = {
      for (final recipientId in orderedUniqueRecipients)
        recipientId: ForwardEdgeEntity.newId,
    };
    final insertedRecipientIds = await _insertActiveEdgesIfAvailable(
      edgeIds: edgeIds,
      beaconId: beaconId,
      senderId: senderId,
      notes: {
        for (final recipientId in orderedUniqueRecipients)
          recipientId: noteForRecipient(recipientId),
      },
      context: context,
      parentEdgeId: parentEdgeId,
      batchId: batchId,
      authorInvite: authorInviteWarmFor != null,
      sweepExemptRecipientIds: {
        for (final recipientId in orderedUniqueRecipients)
          if (authorInviteWarmFor?.call(recipientId) ?? false) recipientId,
      },
    );
    final inserted = [
      for (final recipientId in orderedUniqueRecipients)
        if (insertedRecipientIds.contains(recipientId))
          ForwardEdgeCreated(
            edgeId: edgeIds[recipientId]!,
            recipientId: recipientId,
          ),
    ];
    // Not inserted: either an active edge already exists (already forwarded)
    // or the recipient is availability-paused (skipped).
    final notInserted = [
      for (final recipientId in orderedUniqueRecipients)
        if (!insertedRecipientIds.contains(recipientId)) recipientId,
    ];
    final alreadyActive = notInserted.isEmpty
        ? const <String, String>{}
        : await _lockActiveEdgeIdsByRecipient(
            beaconId: beaconId,
            senderId: senderId,
            recipientIds: notInserted,
          );
    final availabilitySkipped = [
      for (final recipientId in notInserted)
        if (!alreadyActive.containsKey(recipientId)) recipientId,
    ];

    if (inserted.isNotEmpty) {
      await onAfterEdgesInserted?.call();
    }
    return ForwardBatchCreateResult(
      createdEdges: inserted,
      availabilitySkippedRecipientIds: availabilitySkipped,
      alreadyForwardedRecipientIds: [
        for (final recipientId in notInserted)
          if (alreadyActive.containsKey(recipientId)) recipientId,
      ],
      alreadyForwardedEdgeIds: alreadyActive,
    );
  });

  @override
  Future<List<ForwardEdgeEntity>> fetchByBeaconId(String beaconId) =>
      fetchByBeaconIds([beaconId]);

  Future<List<ForwardEdgeEntity>> fetchByBeaconIds(
    Iterable<String> beaconIds,
  ) => _database.managers.beaconForwardEdges
      .filter((e) => e.beaconId.id.isIn(beaconIds) & e.cancelledAt.isNull())
      // The id too: forwards sent together share a time, and any other order
      // would tell a sender that a recipient's row was rewritten.
      .orderBy((e) => e.createdAt.desc() & e.id.desc())
      .get()
      .then((rows) => rows.map(_toEntity).toList());

  @override
  Future<Set<String>> fetchFullChainBeaconIds({
    required String viewerId,
    required Iterable<String> beaconIds,
  }) async {
    final ids = beaconIds.toSet().toList();
    if (ids.isEmpty) return {};
    final rows = await _database
        .customSelect(
          '''
SELECT b.id FROM public.beacon b
WHERE b.id = ANY(\$2::text[]) AND $viewerSeesFullChainSql
''',
          variables: [
            Variable<String>(viewerId),
            Variable<List<String>>(ids, PgTypes.textArray),
          ],
        )
        .get();
    return {for (final row in rows) row.read<String>('id')};
  }

  @override
  Future<List<ForwardTreeEdge>> fetchForwardTree({
    required String beaconId,
    required String viewerId,
  }) => _database
      .customSelect(
        '''
WITH live AS (
  SELECT * FROM public.beacon_forward_edge
  WHERE beacon_id = \$1 AND cancelled_at IS NULL
),
admission AS (
  SELECT DISTINCT ON (offer_user_id) offer_user_id, action
  FROM public.beacon_help_offer_admission_event
  WHERE beacon_id = \$1
  ORDER BY offer_user_id, seq DESC
)
SELECT live.*,
  sender.display_name AS sender_name,
  recipient.display_name AS recipient_name,
  public.block_hides(\$2, live.sender_id) AS sender_hidden,
  public.block_hides(\$2, live.recipient_id) AS recipient_hidden,
  live.recipient_rejected OR EXISTS (
    SELECT 1 FROM public.beacon_author_invite invite
    WHERE invite.forward_edge_id = live.id
      AND invite.status = ${AuthorInviteStatus.declined.code}
  ) AS recipient_declined,
  CASE
    WHEN offer.user_id IS NULL THEN '${ForwardRecipientOfferStatus.none.name}'
    WHEN admission.action IN (${HelpOfferAdmissionAction.decline.smallintValue},
                              ${HelpOfferAdmissionAction.remove.smallintValue})
      THEN '${ForwardRecipientOfferStatus.declinedByAuthor.name}'
    WHEN offer.status = 1 THEN '${ForwardRecipientOfferStatus.withdrawn.name}'
    WHEN admission.action IN (${HelpOfferAdmissionAction.autoAdmit.smallintValue},
                              ${HelpOfferAdmissionAction.accept.smallintValue})
      THEN '${ForwardRecipientOfferStatus.accepted.name}'
    ELSE '${ForwardRecipientOfferStatus.offered.name}'
  END AS recipient_offer
FROM live
JOIN public."user" sender ON sender.id = live.sender_id
JOIN public."user" recipient ON recipient.id = live.recipient_id
LEFT JOIN public.beacon_help_offer offer
  ON offer.beacon_id = live.beacon_id AND offer.user_id = live.recipient_id
LEFT JOIN admission ON admission.offer_user_id = live.recipient_id
ORDER BY live.created_at, live.id
''',
        variables: [
          Variable.withString(beaconId),
          Variable.withString(viewerId),
        ],
        readsFrom: {
          _database.beaconForwardEdges,
          _database.users,
          _database.beaconHelpOffers,
          _database.beaconHelpOfferAdmissionEvents,
        },
      )
      .map((row) {
        final edge = _toEntity(_database.beaconForwardEdges.map(row.data));
        HelpPathNode person(String id, String side) =>
            row.read<bool>('${side}_hidden')
            ? const HelpPathNode.anonymous(1)
            : HelpPathNode.named(
                userId: id,
                displayName: row.read<String>('${side}_name'),
              );
        DateTime? timestamp(String key) => row
            .readNullableWithType(PgTypes.timestampWithTimezone, key)
            ?.dateTime;
        return ForwardTreeEdge(
          edge: edge,
          preapprovedAt: timestamp('preapproved_at'),
          preapprovalConsumedAt: timestamp('preapproval_consumed_at'),
          preapprovalRevokedAt: timestamp('preapproval_revoked_at'),
          sender: person(edge.senderId, 'sender'),
          recipient: person(edge.recipientId, 'recipient'),
          recipientDeclined: row.read<bool>('recipient_declined'),
          recipientOffer: ForwardRecipientOfferStatus.values.byName(
            row.read<String>('recipient_offer'),
          ),
        );
      })
      .get();

  @override
  Future<List<ForwardEdgeEntity>> fetchHelpOffererPathChain({
    required String beaconId,
    required String helpOffererId,
    required String viewerId,
  }) async {
    // Recursive CTE returns just the edge ids that participate in either the
    // help offerer's or the viewer's ancestor closure for this beacon. Reading
    // the full row via [managers.beaconForwardEdges] keeps the timestamptz
    // mapping consistent with [fetchByBeaconId] (PgDateTime -> DateTime).
    final idRows = await _database
        .customSelect(
          r'''
          WITH RECURSIVE chain AS (
            SELECT e.id, e.parent_edge_id
              FROM beacon_forward_edge e
             WHERE e.beacon_id    = $1
               AND e.cancelled_at IS NULL
               AND ( e.recipient_id = $2
                     OR e.recipient_id = $3
                     OR e.sender_id    = $3 )
            UNION
            SELECT p.id, p.parent_edge_id
              FROM beacon_forward_edge p
              JOIN chain c ON p.id = c.parent_edge_id
             WHERE p.cancelled_at IS NULL
          )
          SELECT id FROM chain
          ''',
          variables: [
            Variable.withString(beaconId),
            Variable.withString(helpOffererId),
            Variable.withString(viewerId),
          ],
        )
        .get();
    final ids = idRows.map((r) => r.read<String>('id')).toList();
    if (ids.isEmpty) return const [];
    return _database.managers.beaconForwardEdges
        .filter((e) => e.id.isIn(ids))
        .orderBy((e) => e.createdAt.asc())
        .get()
        .then((rows) => rows.map(_toEntity).toList());
  }

  @override
  Future<List<HelpPathNode>> fetchHelpPath({
    required String beaconId,
    required String helperId,
    required String authorId,
    required DateTime offerCreatedAt,
    String? viewerId,
  }) async {
    final arrival = await ClosureRepository(_database).selectArrivalEdge(
      beaconId: beaconId,
      helperId: helperId,
      offerCreatedAt: offerCreatedAt,
    );
    if (arrival == null) return const [];
    final edges = await fetchHelpOffererPathChain(
      beaconId: beaconId,
      helpOffererId: helperId,
      viewerId: viewerId ?? helperId,
    );
    final byId = {for (final edge in edges) edge.id: edge};
    final ancestors = <ForwardEdgeEntity>[];
    final visited = <String>{};
    ForwardEdgeEntity? edge = arrival;
    while (edge != null && edge.beaconId == beaconId && visited.add(edge.id)) {
      if (edge.cancelledAt == null) ancestors.add(edge);
      final parentId = edge.parentEdgeId;
      if (edge.senderId == authorId || parentId == null) break;
      // A cancelled edge is absent from the graph projection. Walk through
      // it to retain the remaining ancestors of the original arrival route.
      edge = byId[parentId] ?? await fetchById(parentId);
    }
    final ids = <String>[
      authorId,
      if (ancestors.isNotEmpty &&
          ancestors.last.parentEdgeId == null &&
          ancestors.last.senderId != authorId)
        ancestors.last.senderId,
      for (final ancestor in ancestors.reversed)
        if (ancestor.recipientId != authorId) ancestor.recipientId,
    ];
    if (ids.last != helperId) ids.add(helperId);

    return _database
        .customSelect(
          r'''
SELECT person.id, person.display_name,
       CASE WHEN $2::text IS NULL THEN false
            ELSE public.block_hides($2, person.id) END AS hidden
FROM unnest($1::text[]) WITH ORDINALITY AS route(user_id, position)
JOIN public."user" person ON person.id = route.user_id
ORDER BY route.position
''',
          variables: [
            Variable<List<String>>(ids, PgTypes.textArray),
            Variable<String>(viewerId),
          ],
          readsFrom: {_database.users},
        )
        .map(
          (person) => person.read<bool>('hidden')
              ? const HelpPathNode.anonymous(1)
              : HelpPathNode.named(
                  userId: person.read<String>('id'),
                  displayName: person.read<String>('display_name'),
                ),
        )
        .get();
  }

  /// Distinct users who sent at least one forward edge for this beacon.
  @override
  Future<List<String>> fetchDistinctSenderIdsByBeaconId(String beaconId) =>
      _database.managers.beaconForwardEdges
          .filter((e) => e.beaconId.id(beaconId) & e.cancelledAt.isNull())
          .orderBy((e) => e.createdAt.desc() & e.id.desc())
          .get()
          .then(
            (rows) => rows.map((r) => r.senderId).toSet().toList(),
          );

  @override
  Future<List<ForwardEdgeEntity>> fetchByRecipientId(
    String recipientId, {
    String? context,
  }) => _database.managers.beaconForwardEdges
      .filter(
        context == null
            ? (e) => e.recipientId.id(recipientId) & e.cancelledAt.isNull()
            : (e) =>
                  e.recipientId.id(recipientId) &
                  e.context.equals(context) &
                  e.cancelledAt.isNull(),
      )
      .orderBy((e) => e.createdAt.desc())
      .get()
      .then((rows) => rows.map(_toEntity).toList());

  @override
  Future<bool> isDirectAuthorForward({
    required String beaconId,
    required String authorId,
    required String userId,
  }) => _database.managers.beaconForwardEdges
      .filter(
        (e) =>
            e.beaconId.id(beaconId) &
            e.senderId.id(authorId) &
            e.recipientId.id(userId) &
            e.cancelledAt.isNull(),
      )
      .exists();

  @override
  Future<List<ForwardEdgeEntity>> fetchActiveInboundEdges({
    required String beaconId,
    required String recipientId,
  }) => _database.managers.beaconForwardEdges
      .filter(
        (e) =>
            e.beaconId.id(beaconId) &
            e.recipientId.id(recipientId) &
            e.cancelledAt.isNull(),
      )
      .orderBy((e) => e.createdAt.desc() & e.id.desc())
      .get()
      .then((rows) => rows.map(_toEntity).toList());

  @override
  Future<bool> hasOrdinaryActiveInboundEdge({
    required String beaconId,
    required String recipientId,
  }) async {
    final row = await _database
        .customSelect(
          r'''
SELECT EXISTS (
  SELECT 1 FROM public.beacon_forward_edge e
  WHERE e.beacon_id = $1 AND e.recipient_id = $2
    AND public.contact_edge_is_eligible(e)
) AS remains
''',
          variables: [
            Variable.withString(beaconId),
            Variable.withString(recipientId),
          ],
        )
        .getSingle();
    return row.read<bool>('remains');
  }

  @override
  Future<List<ForwardEdgeEntity>> lockActiveInboundEdges({
    required String beaconId,
    required String recipientId,
  }) async {
    final idRows = await _database
        .customSelect(
          r'''
SELECT id
FROM beacon_forward_edge
WHERE beacon_id = $1
  AND recipient_id = $2
  AND cancelled_at IS NULL
FOR SHARE
''',
          variables: [
            Variable.withString(beaconId),
            Variable.withString(recipientId),
          ],
        )
        .get();
    if (idRows.isEmpty) return const [];
    final ids = idRows.map((r) => r.read<String>('id')).toList();
    return _database.managers.beaconForwardEdges
        .filter((e) => e.id.isIn(ids))
        .orderBy((e) => e.createdAt.desc())
        .get()
        .then((rows) => rows.map(_toEntity).toList());
  }

  @override
  Future<List<ForwardEdgeEntity>> fetchAllByBeaconId(String beaconId) =>
      _database.managers.beaconForwardEdges
          .filter((e) => e.beaconId.id(beaconId))
          .orderBy((e) => e.createdAt.asc())
          .get()
          .then((rows) => rows.map(_toEntity).toList());

  @override
  Future<int> countPriorOutgoingBatches({
    required String beaconId,
    required String senderId,
    required String batchId,
  }) => _database
      .customSelect(
        r'''
SELECT count(DISTINCT batch_id)::int AS c
FROM beacon_forward_edge
WHERE beacon_id = $1
  AND sender_id = $2
  AND batch_id IS NOT NULL
  AND batch_id <> $3
''',
        variables: [
          Variable.withString(beaconId),
          Variable.withString(senderId),
          Variable.withString(batchId),
        ],
      )
      .map((r) => r.read<int>('c'))
      .getSingle();

  @override
  Future<ForwardEdgeEntity?> findActiveEdge({
    required String beaconId,
    required String senderId,
    required String recipientId,
  }) => _database.managers.beaconForwardEdges
      .filter(
        (e) =>
            e.beaconId.id(beaconId) &
            e.senderId.id(senderId) &
            e.recipientId.id(recipientId) &
            e.cancelledAt.isNull(),
      )
      .getSingleOrNull()
      .then((row) => row == null ? null : _toEntity(row));

  @override
  Future<void> createForInviteAccept({
    required String beaconId,
    required String senderId,
    required String recipientId,
    String? parentEdgeId,
  }) => _database.withMutatingUser(recipientId, () async {
    await _insertActiveEdge(
      beaconId: beaconId,
      senderId: senderId,
      recipientId: recipientId,
      note: '',
      parentEdgeId: parentEdgeId,
    );
  });

  @override
  Future<Set<String>> fetchRecipientIdsForwardedBySenderWithinDays({
    required String senderId,
    required int withinDays,
  }) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT DISTINCT recipient_id
FROM beacon_forward_edge
WHERE sender_id = $1
  AND created_at >= now() - make_interval(days => $2::integer)
''',
          variables: [
            Variable.withString(senderId),
            Variable<int>(withinDays),
          ],
        )
        .get();
    return rows.map((r) => r.read<String>('recipient_id')).toSet();
  }

  /// Inserts one edge per entry of [edgeIds] (recipient id → edge id) in one
  /// statement and returns the recipients that got a new edge. A recipient is
  /// skipped when the sender already has an active edge to them or they are
  /// availability-paused.
  Future<Set<String>> _insertActiveEdgesIfAvailable({
    required Map<String, String> edgeIds,
    required String beaconId,
    required String senderId,
    required Map<String, String> notes,
    required bool authorInvite,
    required Set<String> sweepExemptRecipientIds,
    String? context,
    String? parentEdgeId,
    String? batchId,
  }) async {
    final recipientIds = edgeIds.keys.toList();
    if (recipientIds.isEmpty) return {};
    // Use the insert statement's time, after the availability locks were
    // granted. An unavailable Post is distinct from a paused recipient.
    final rows = await _database
        .customSelect(
          '''
WITH unavailable_post AS (
  SELECT 1 FROM public.beacon b WHERE b.id = \$1 AND $postUnavailableSql
), inserted AS (
INSERT INTO public.beacon_forward_edge (
  id,
  beacon_id,
  sender_id,
  recipient_id,
  note,
  context,
  parent_edge_id,
  batch_id,
  contact_sweep_exempt,
  quiet_delivery
)
SELECT
  r.edge_id,
  \$1,
  \$2,
  r.recipient_id,
  r.note,
  \$3,
  \$4,
  \$5,
  r.recipient_id = ANY(\$6::text[]),
  NOT \$10 AND $quietDeliverySql
FROM unnest(\$7::text[], \$8::text[], \$9::text[])
  WITH ORDINALITY AS r(edge_id, recipient_id, note, ord)
WHERE NOT EXISTS (
  SELECT 1
  FROM public.beacon_forward_edge e
  WHERE e.beacon_id = \$1
    AND e.sender_id = \$2
    AND e.recipient_id = r.recipient_id
    AND e.cancelled_at IS NULL
)
AND NOT EXISTS (
  SELECT 1
  FROM public.user_availability ua
  WHERE ua.user_id = r.recipient_id
    AND ua.resume_on > (CURRENT_TIMESTAMP AT TIME ZONE 'UTC')::date
)
AND NOT EXISTS (SELECT 1 FROM unavailable_post)
ORDER BY r.ord
ON CONFLICT (beacon_id, sender_id, recipient_id) WHERE cancelled_at IS NULL
DO NOTHING
RETURNING id, recipient_id
), invitations AS (
  INSERT INTO public.author_invite_edge (forward_edge_id)
  SELECT id FROM inserted WHERE \$10
)
SELECT recipient_id FROM inserted
UNION ALL
SELECT NULL::text FROM unavailable_post
''',
          variables: [
            Variable.withString(beaconId),
            Variable.withString(senderId),
            Variable(context),
            Variable(parentEdgeId),
            Variable(batchId),
            Variable<List<String>>(
              sweepExemptRecipientIds.toList(),
              PgTypes.textArray,
            ),
            Variable<List<String>>(
              [for (final id in recipientIds) edgeIds[id]!],
              PgTypes.textArray,
            ),
            Variable<List<String>>(recipientIds, PgTypes.textArray),
            Variable<List<String>>(
              [for (final id in recipientIds) notes[id]!],
              PgTypes.textArray,
            ),
            Variable.withBool(authorInvite),
          ],
          readsFrom: {_database.beaconForwardEdges},
        )
        .get();
    return {
      for (final row in rows)
        row.readNullable<String>('recipient_id') ??
            (throw const PostNotOpenException()),
    };
  }

  Future<Map<String, String>> _lockActiveEdgeIdsByRecipient({
    required String beaconId,
    required String senderId,
    required List<String> recipientIds,
  }) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT recipient_id, id
FROM public.beacon_forward_edge
WHERE beacon_id = $1
  AND sender_id = $2
  AND cancelled_at IS NULL
  AND recipient_id = ANY($3::text[])
ORDER BY id FOR SHARE
''',
          variables: [
            Variable.withString(beaconId),
            Variable.withString(senderId),
            Variable<List<String>>(recipientIds, PgTypes.textArray),
          ],
        )
        .get();
    return {
      for (final row in rows)
        row.read<String>('recipient_id'): row.read<String>('id'),
    };
  }

  /// Takes every recipient's availability advisory lock in one statement,
  /// in ascending id order ([sortedUserIds] must already be sorted).
  Future<void> _acquireAvailabilityLocks(List<String> sortedUserIds) =>
      _database
          .customSelect(
            r'''
SELECT pg_advisory_xact_lock(hashtextextended('user_availability:' || id, 4242))
FROM (SELECT id FROM unnest($1::text[]) WITH ORDINALITY AS t(id, ord) ORDER BY ord) AS ids
''',
            variables: [
              Variable<List<String>>(sortedUserIds, PgTypes.textArray),
            ],
          )
          .get();

  Future<void> _insertActiveEdge({
    String? edgeId,
    required String beaconId,
    required String senderId,
    required String recipientId,
    required String note,
    String? context,
    String? parentEdgeId,
    String? batchId,
  }) => _database
      .into(_database.beaconForwardEdges)
      .insert(
        BeaconForwardEdgesCompanion.insert(
          id: edgeId == null ? const Value.absent() : Value(edgeId),
          beaconId: beaconId,
          senderId: senderId,
          recipientId: recipientId,
          note: Value(note),
          context: Value(context),
          parentEdgeId: Value(parentEdgeId),
          batchId: Value(batchId),
        ),
        onConflict: DoNothing(),
      );

  static ForwardEdgeEntity _toEntity(BeaconForwardEdge row) =>
      ForwardEdgeEntity(
        id: row.id,
        beaconId: row.beaconId,
        senderId: row.senderId,
        recipientId: row.recipientId,
        note: row.note,
        context: row.context,
        parentEdgeId: row.parentEdgeId,
        batchId: row.batchId,
        createdAt: row.createdAt.dateTime,
        recipientRejected: row.recipientRejected,
        recipientRejectionMessage: row.recipientRejectionMessage,
        cancelledAt: row.cancelledAt?.dateTime,
        recipientReadAt: row.recipientReadAt?.dateTime,
      );

  @override
  Future<int> resolveDueContacts({required int limit}) async {
    // The claim is a materialized CTE so it runs once. As a FROM subquery a
    // nested loop could rescan it per target row; each rescan's LockRows
    // skips the rows this UPDATE already changed, so LIMIT handed out the
    // next chunk and one statement claimed the whole backlog (tentura-7ri7).
    final rows = await _database
        .customSelect(
          '''
WITH due AS MATERIALIZED (
  SELECT f.id FROM public.beacon_forward_edge f
  WHERE f.contact_resolved_at IS NULL
    AND f.contact_deadline_at <= now()
    AND public.contact_edge_is_eligible(f)
    AND NOT EXISTS (
      SELECT 1 FROM public.inbox_item i
      WHERE i.user_id = f.recipient_id AND i.beacon_id = f.beacon_id
        AND i.status = 1)
  ORDER BY f.contact_deadline_at
  LIMIT \$1
  FOR UPDATE SKIP LOCKED
)
UPDATE public.beacon_forward_edge e
SET contact_outcome = $_deadlineOutcomeSql, contact_resolved_at = now()
FROM due
WHERE e.id = due.id
RETURNING e.id
''',
          variables: [Variable<int>(limit)],
        )
        .get();
    return rows.length;
  }

  /// The outcome of the unanswered edge `e` as of its deadline, however late
  /// the sweep runs.
  ///
  /// Passed over means: after `e` arrived the recipient first opened another
  /// item, which somebody else's ordinary forward had brought them by then.
  /// An item the sender of `e` forwarded to them too never counts.
  static final _deadlineOutcomeSql =
      '''
CASE
  WHEN EXISTS (
    SELECT 1 FROM public.beacon_field_seen own
    WHERE own.user_id = e.recipient_id AND own.beacon_id = e.beacon_id
      AND (own.opened_at IS NULL OR own.opened_at <= e.contact_deadline_at)
  ) THEN (
    SELECT CASE WHEN b.kind = ${BeaconKind.post.value}
      THEN ${ContactOutcome.noEvidence.code}
      ELSE ${ContactOutcome.openedAndSilent.code} END
    FROM public.beacon b WHERE b.id = e.beacon_id
  )
  WHEN EXISTS (
    SELECT 1 FROM public.beacon_field_seen other
    WHERE other.user_id = e.recipient_id AND other.beacon_id <> e.beacon_id
      AND other.opened_at > e.created_at
      AND other.opened_at <= e.contact_deadline_at
      AND EXISTS (
        SELECT 1 FROM public.beacon_forward_edge f
        WHERE f.beacon_id = other.beacon_id
          AND f.recipient_id = e.recipient_id
          AND f.sender_id <> e.sender_id
          AND f.created_at <= other.opened_at
          AND (f.cancelled_at IS NULL OR f.cancelled_at > other.opened_at)
          AND public.contact_edge_is_ordinary(f))
      AND NOT EXISTS (
        SELECT 1 FROM public.beacon_forward_edge f
        WHERE f.beacon_id = other.beacon_id
          AND f.recipient_id = e.recipient_id
          AND f.sender_id = e.sender_id
          AND f.created_at <= e.contact_deadline_at)
  ) THEN ${ContactOutcome.passedOver.code}
  ELSE ${ContactOutcome.noEvidence.code}
END''';

  @override
  Future<bool> recordCantHelp({
    required String beaconId,
    required String recipientId,
  }) async {
    final row = await _database
        .customSelect(
          r'SELECT public.contact_record_cant_help($1, $2, true) AS recorded',
          variables: [
            Variable.withString(beaconId),
            Variable.withString(recipientId),
          ],
        )
        .getSingle();
    return row.read<bool>('recorded');
  }
}
