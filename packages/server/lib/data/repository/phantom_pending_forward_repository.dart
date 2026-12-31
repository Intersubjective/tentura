import 'package:injectable/injectable.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/phantom_pending_forward.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_pending_forward_repository_port.dart';

import '../database/tentura_db.dart';
import 'attention_dispatch_repository.dart';
import 'beacon_hierarchy_repository.dart';
import 'closure_repository.dart';
import 'forward_parent_chain_lock.dart';
import 'owner_graph_unit_of_work.dart';
import 'post_availability_sql.dart';

// Former PENDING_REVIEW, still decoded as closed by BeaconStatus.
const _legacyClosedStatus = 4;

@LazySingleton(as: PhantomPendingForwardRepositoryPort)
final class PhantomPendingForwardRepository
    implements PhantomPendingForwardRepositoryPort {
  PhantomPendingForwardRepository(
    this._database, [
    AttentionDispatchRepository? attention,
  ]) : _attention = attention ?? AttentionDispatchRepository(_database);

  final TenturaDb _database;
  final AttentionDispatchRepository _attention;

  @override
  Future<
    List<
      ({
        String id,
        String phantomId,
        String senderId,
        String displayName,
        PhantomPendingForwardState state,
        String? mergeId,
        bool isAccount,
      })
    >
  >
  listForRequest({
    required String viewerId,
    required String beaconId,
  }) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT f.id, f.phantom_id, f.sender_id,
       COALESCE(recipient.display_name, p.display_name) AS display_name, f.state,
       recipient.id IS NOT NULL AS is_account,
       CASE WHEN f.sender_id = $1 AND f.state = 'offered' THEN f.merge_id END AS offer_merge_id
FROM public.phantom_pending_forward f
JOIN public.beacon b ON b.id = f.beacon_id
JOIN public.phantom p ON p.id = f.phantom_id AND p.owner_id = f.sender_id
LEFT JOIN public."user" recipient
  ON recipient.id = f.recipient_id AND f.sender_id = $1
  AND f.state IN ('offered', 'lapsed')
WHERE f.beacon_id = $2 AND (f.sender_id = $1 OR b.user_id = $1)
  AND b.kind = $3 AND f.state IN ('pending', 'offered', 'lapsed')
ORDER BY f.created_at DESC, f.id DESC
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(beaconId),
            Variable.withInt(BeaconKind.request.value),
          ],
        )
        .get();
    return [
      for (final row in rows)
        (
          id: row.read<String>('id'),
          phantomId: row.read<String>('phantom_id'),
          senderId: row.read<String>('sender_id'),
          displayName: row.read<String>('display_name'),
          state: PhantomPendingForwardState.values.byName(
            row.read<String>('state'),
          ),
          mergeId: row.readNullable<String>('offer_merge_id'),
          isAccount: row.read<bool>('is_account'),
        ),
    ];
  }

  @override
  Future<void> hideOfferPrompt(
    OwnerGraphScope scope, {
    required String senderId,
    required String beaconId,
    required String id,
    required String mergeId,
  }) {
    requireOwnerGraphScope(_database, scope, senderId);
    return _attention.hideRequestForwardOffer(
      ownerId: senderId,
      beaconId: beaconId,
      pendingForwardId: id,
      mergeId: mergeId,
    );
  }

  @override
  Future<bool> hasPending({
    required String phantomId,
    required String senderId,
    required String beaconId,
  }) => _database.managers.phantomPendingForwards
      .filter(
        (row) =>
            row.phantomId.id(phantomId) &
            row.senderId.id(senderId) &
            row.beaconId.kind.equals(BeaconKind.request.value) &
            row.beaconId.id(beaconId) &
            row.state.equals(PhantomPendingForwardState.pending),
      )
      .exists();

  @override
  Future<bool> hasRequestShare({
    required String phantomId,
    required String senderId,
    required String beaconId,
  }) => _database.managers.phantomPendingForwards
      .filter(
        (row) =>
            row.phantomId.id(phantomId) &
            row.senderId.id(senderId) &
            row.beaconId.kind.equals(BeaconKind.request.value) &
            row.beaconId.id(beaconId),
      )
      .exists();

  @override
  Future<bool> hasPendingRequestAlreadyForwardedTo({
    required String phantomId,
    required String senderId,
    required String recipientId,
    required String? beaconId,
  }) => _database
      .customSelect(
        r'''
SELECT EXISTS (
  SELECT 1
  FROM public.phantom_pending_forward AS pending
  JOIN public.beacon AS b ON b.id = pending.beacon_id
  JOIN public.beacon_forward_edge AS delivered
    ON delivered.beacon_id = pending.beacon_id
    AND delivered.sender_id = pending.sender_id
  WHERE pending.phantom_id = $1 AND pending.sender_id = $2
    AND b.kind = $5 AND pending.state = 'pending'
    AND delivered.recipient_id = $3 AND delivered.cancelled_at IS NULL
    AND ($4::text IS NULL OR pending.beacon_id = $4)
) AS already_forwarded
''',
        variables: [
          Variable.withString(phantomId),
          Variable.withString(senderId),
          Variable.withString(recipientId),
          Variable<String>(beaconId),
          Variable.withInt(BeaconKind.request.value),
        ],
      )
      .map((row) => row.read<bool>('already_forwarded'))
      .getSingle();

  @override
  Future<bool> hasDelivered({
    required String phantomId,
    required String senderId,
    required String beaconId,
    required String recipientId,
  }) => _database.managers.phantomPendingForwards
      .filter(
        (row) =>
            row.phantomId.id(phantomId) &
            row.senderId.id(senderId) &
            row.beaconId.id(beaconId) &
            row.recipientId.id(recipientId) &
            row.state.equals(PhantomPendingForwardState.delivered),
      )
      .exists();

  @override
  Future<String?> findClosedRequestShare({
    required String phantomId,
    required String senderId,
  }) async {
    final matches = await _database
        .customSelect(
          r'''
SELECT DISTINCT f.beacon_id
FROM public.phantom_pending_forward AS f
JOIN public.beacon AS b ON b.id = f.beacon_id
WHERE f.phantom_id = $1 AND f.sender_id = $2
  AND b.kind = $3 AND b.status IN ($4, $5)
LIMIT 2
''',
          variables: [
            Variable.withString(phantomId),
            Variable.withString(senderId),
            Variable.withInt(BeaconKind.request.value),
            Variable.withInt(BeaconStatus.closed.smallintValue),
            Variable.withInt(_legacyClosedStatus),
          ],
        )
        .get();
    return matches.length == 1
        ? matches.single.read<String>('beacon_id')
        : null;
  }

  @override
  Future<({String senderId, String beaconId})?> findManualDelivery({
    required String code,
    required String? beaconId,
  }) async {
    final matches = await _database
        .customSelect(
          r'''
SELECT DISTINCT f.sender_id, f.beacon_id
FROM public.phantom_pending_forward AS f
JOIN public.phantom_merge AS m ON m.id = f.merge_id
JOIN public.beacon_forward_edge AS e ON e.id = f.forward_edge_id
JOIN public.beacon AS b ON b.id = f.beacon_id
WHERE f.state = 'delivered'
  AND m.origin = $1 AND m.undone_at IS NULL
  AND m.undo->>'revokedInviteCode' = $2
  AND e.cancelled_at IS NULL
  AND b.kind = $3 AND b.status IN ($4, $5)
  AND ($6::text IS NULL OR f.beacon_id = $6)
LIMIT 2
''',
          variables: [
            Variable.withInt(PhantomMergeOrigin.manualLink.code),
            Variable.withString(code),
            Variable.withInt(BeaconKind.request.value),
            Variable.withInt(BeaconStatus.closed.smallintValue),
            Variable.withInt(_legacyClosedStatus),
            Variable<String>(beaconId),
          ],
        )
        .get();
    if (matches.length != 1) return null;
    final row = matches.single;
    return (
      senderId: row.read<String>('sender_id'),
      beaconId: row.read<String>('beacon_id'),
    );
  }

  @override
  Future<void> lapseBlocked(
    OwnerGraphScope scope, {
    required String phantomId,
    required String senderId,
    String? beaconId,
    String? unclaimedInviteId,
  }) async {
    requireOwnerGraphScope(_database, scope, senderId);
    await _database.customUpdate(
      r'''
UPDATE public.phantom_pending_forward
SET state = 'lapsed', lapse_reason = $4, resolved_at = now()
WHERE phantom_id = $1 AND sender_id = $2 AND state = 'pending'
  AND ($5::text IS NULL OR beacon_id = $5)
  AND ($3::text IS NULL OR EXISTS (
    SELECT 1 FROM public.invitation
    WHERE id = $3 AND phantom_id = $1 AND user_id = $2 AND invited_id IS NULL
    FOR UPDATE
  ))
''',
      variables: [
        Variable.withString(phantomId),
        Variable.withString(senderId),
        Variable<String>(unclaimedInviteId),
        Variable.withString(PhantomForwardLapsed.forwardNoLongerAllowed.reason),
        Variable<String>(beaconId),
      ],
      updates: {_database.phantomPendingForwards},
      updateKind: UpdateKind.update,
    );
  }

  @override
  Future<bool> record(
    OwnerGraphScope scope, {
    required String id,
    required String phantomId,
    required String senderId,
    required String beaconId,
    required String? parentForwardEdgeId,
    required String note,
    bool preapprove = false,
    AgentOperationKey? agentOperation,
  }) async {
    requireOwnerGraphScope(_database, scope, senderId);
    final count = await _database.customUpdate(
      r'''
INSERT INTO public.phantom_pending_forward
  (id, phantom_id, sender_id, beacon_id, parent_forward_edge_id, note, preapproved_at,
   preapproved_by_operation, preapproved_by_grant)
SELECT $1, id, owner_id, $4, $5, $6, CASE WHEN $7 THEN now() END, $8, $9::text::uuid
FROM public.phantom
WHERE id = $2 AND owner_id = $3
ON CONFLICT (phantom_id, beacon_id) WHERE state IN ('pending', 'claimed')
DO UPDATE SET preapproved_at = excluded.preapproved_at,
              preapproved_by_operation = excluded.preapproved_by_operation,
              preapproved_by_grant = excluded.preapproved_by_grant
WHERE excluded.preapproved_at IS NOT NULL AND phantom_pending_forward.preapproved_at IS NULL
''',
      variables: [
        Variable.withString(id),
        Variable.withString(phantomId),
        Variable.withString(senderId),
        Variable.withString(beaconId),
        Variable<String>(parentForwardEdgeId),
        Variable.withString(note),
        Variable.withBool(preapprove),
        Variable<String>(agentOperation?.operationId),
        Variable<String>(agentOperation?.grantId),
      ],
      updates: {_database.phantomPendingForwards},
      updateKind: UpdateKind.insert,
    );
    return count == 1;
  }

  @override
  Future<PhantomPendingForward?> findById({
    required String senderId,
    required String id,
  }) async {
    final row =
        await (_database.select(_database.phantomPendingForwards)..where(
              (row) => row.id.equals(id) & row.senderId.equals(senderId),
            ))
            .getSingleOrNull();
    if (row == null) return null;
    return (
      id: row.id,
      phantomId: row.phantomId,
      senderId: row.senderId,
      beaconId: row.beaconId,
      parentForwardEdgeId: row.parentForwardEdgeId,
      note: row.note,
      createdAt: row.createdAt.dateTime,
      state: row.state,
      mergeId: row.mergeId,
      recipientId: row.recipientId,
      forwardEdgeId: row.forwardEdgeId,
      lapseReason: row.lapseReason,
      resolvedAt: row.resolvedAt?.dateTime,
    );
  }

  @override
  Future<List<PhantomForwardClaim>> assignForMerge(
    OwnerGraphScope scope, {
    required String phantomId,
    required String senderId,
    required String mergeId,
    required String recipientId,
    required PhantomForwardDeliverySource source,
  }) async {
    requireOwnerGraphScope(_database, scope, senderId);
    final rows = await _database.customWriteReturning(
      '''
WITH assigned AS (
  UPDATE public.phantom_pending_forward f
  SET state = CASE WHEN unavailable THEN 'lapsed' ELSE \$5 END,
      merge_id = \$3, recipient_id = \$4,
      lapse_reason = CASE WHEN unavailable THEN \$6 END,
      resolved_at = CASE WHEN unavailable THEN statement_timestamp() END
  FROM public.beacon b
  CROSS JOIN LATERAL (SELECT \$5 = 'offered' AND $postUnavailableSql AS unavailable) availability
  WHERE f.phantom_id = \$1 AND f.sender_id = \$2 AND f.state = 'pending'
    AND b.id = f.beacon_id
  RETURNING f.id, f.sender_id, f.beacon_id, f.parent_forward_edge_id, f.merge_id, f.created_at, f.state
)
SELECT id, sender_id, beacon_id, parent_forward_edge_id, merge_id
FROM assigned WHERE state = \$5 ORDER BY created_at, id
''',
      variables: [
        Variable.withString(phantomId),
        Variable.withString(senderId),
        Variable.withString(mergeId),
        Variable.withString(recipientId),
        Variable.withString(source.state.name),
        Variable.withString(PhantomForwardLapsed.forwardNoLongerAllowed.reason),
      ],
      updates: {_database.phantomPendingForwards},
      updateKind: UpdateKind.update,
    );
    if (source == PhantomForwardDeliverySource.inviteClaim) {
      return rows.map(_claim).toList();
    }
    if (rows.isEmpty) return const [];
    final recipient = await _database
        .customSelect(
          r'SELECT display_name FROM public."user" WHERE id = $1',
          variables: [Variable.withString(recipientId)],
        )
        .getSingle();
    final displayName = recipient.read<String>('display_name');
    for (final row in rows) {
      await _attention.recordRequestForwardOffered(
        ownerId: senderId,
        beaconId: row.read<String>('beacon_id'),
        pendingForwardId: row.read<String>('id'),
        mergeId: mergeId,
        linkedRecipientId: recipientId,
        displayName: displayName,
      );
    }
    return const [];
  }

  @override
  Future<List<PhantomForwardClaim>> findClaims() async {
    final rows = await _database.customSelect('''
SELECT id, sender_id, beacon_id, parent_forward_edge_id, merge_id
FROM public.phantom_pending_forward
WHERE state = 'claimed'
ORDER BY created_at, id
''').get();
    return rows.map(_claim).toList();
  }

  static PhantomForwardClaim _claim(QueryRow row) => (
    id: row.read<String>('id'),
    senderId: row.read<String>('sender_id'),
    beaconId: row.read<String>('beacon_id'),
    parentForwardEdgeId: row.readNullable<String>('parent_forward_edge_id'),
    mergeId: row.readNullable<String>('merge_id'),
  );

  @override
  Future<bool> lockPreapprovedRequest(
    OwnerGraphScope scope,
    PhantomForwardClaim claim,
  ) async {
    requireOwnerGraphScope(_database, scope, claim.senderId);
    // The owner scope serializes upgrades. A claim can have been upgraded
    // since the worker fetched it, so do not rely on the queued snapshot.
    final approval = await _database
        .customSelect(
          r'''
SELECT id FROM public.phantom_pending_forward
WHERE id = $1 AND sender_id = $2 AND beacon_id = $3 AND preapproved_at IS NOT NULL
''',
          variables: [
            Variable.withString(claim.id),
            Variable.withString(claim.senderId),
            Variable.withString(claim.beaconId),
          ],
        )
        .getSingleOrNull();
    if (approval == null) return false;
    await BeaconHierarchyRepository(_database).lockMutationScope();
    await ClosureRepository(_database).lockRequest(claim.beaconId);
    return true;
  }

  @override
  Future<void> lockDeliveryRecipient(
    OwnerGraphScope scope,
    PhantomForwardClaim claim,
  ) {
    requireOwnerGraphScope(_database, scope, claim.senderId);
    // Erasure locks the user before cascading to forward and pending rows.
    // Read the pending row without locking it until the recipient is pinned.
    return _database.customStatement(
      r'''
SELECT id FROM public."user"
WHERE id = (
  SELECT recipient_id FROM public.phantom_pending_forward
  WHERE id = $1 AND sender_id = $2
)
FOR KEY SHARE
''',
      [claim.id, claim.senderId],
    );
  }

  @override
  Future<bool> lockParentChain(
    OwnerGraphScope scope,
    PhantomForwardClaim claim,
  ) {
    requireOwnerGraphScope(_database, scope, claim.senderId);
    return lockActiveForwardParentChain(_database, claim.parentForwardEdgeId);
  }

  @override
  Future<PhantomForwardClaimTarget?> lockDelivery(
    OwnerGraphScope scope,
    PhantomForwardClaim claim, {
    required PhantomForwardDeliverySource source,
  }) async {
    requireOwnerGraphScope(_database, scope, claim.senderId);
    final row = await _database
        .customSelect(
          r'''
SELECT f.note, b.kind,
       CASE WHEN f.merge_id = p.current_merge_id AND f.recipient_id = p.merged_user_id
            THEN f.recipient_id END AS current_recipient_id
FROM public.phantom_pending_forward f
JOIN public.beacon b ON b.id = f.beacon_id
JOIN public.phantom p ON p.id = f.phantom_id AND p.owner_id = f.sender_id
WHERE f.id = $1 AND f.sender_id = $2 AND f.merge_id IS NOT DISTINCT FROM $3
  AND f.state = $6 AND f.beacon_id = $4
  AND f.parent_forward_edge_id IS NOT DISTINCT FROM $5
FOR UPDATE OF f
''',
          variables: [
            Variable.withString(claim.id),
            Variable.withString(claim.senderId),
            Variable<String>(claim.mergeId),
            Variable.withString(claim.beaconId),
            Variable<String>(claim.parentForwardEdgeId),
            Variable.withString(source.state.name),
          ],
        )
        .getSingleOrNull();
    if (row == null) return null;
    final recipientId = row.readNullable<String>('current_recipient_id');
    return recipientId == null
        ? const PhantomForwardRecipientGone()
        : PhantomForwardDelivery(
            kind: BeaconKind.fromValue(row.read<int>('kind')),
            recipientId: recipientId,
            note: row.read<String>('note'),
          );
  }

  @override
  Future<void> resolve(
    OwnerGraphScope scope,
    PhantomForwardClaim claim,
    PhantomForwardResolution resolution, {
    PhantomForwardDeliverySource source =
        PhantomForwardDeliverySource.inviteClaim,
  }) async {
    requireOwnerGraphScope(_database, scope, claim.senderId);
    final (state, edgeId, reason) = switch (resolution) {
      PhantomForwardDelivered(:final edgeId) => ('delivered', edgeId, null),
      PhantomForwardLapsed(:final reason) => ('lapsed', null, reason),
    };
    final updated = await _database.customUpdate(
      r'''
UPDATE public.phantom_pending_forward
SET state = $4, forward_edge_id = $5, lapse_reason = $6, resolved_at = now()
WHERE id = $1 AND sender_id = $2 AND merge_id IS NOT DISTINCT FROM $3
  AND state = $7
''',
      variables: [
        Variable.withString(claim.id),
        Variable.withString(claim.senderId),
        Variable<String>(claim.mergeId),
        Variable.withString(state),
        Variable<String>(edgeId),
        Variable<String>(reason),
        Variable.withString(source.state.name),
      ],
      updates: {_database.phantomPendingForwards},
      updateKind: UpdateKind.update,
    );
    if (updated != 1) {
      throw StateError('Lost pending forward claim ${claim.id}');
    }
  }

  @override
  Future<void> recordJoinerCard(
    OwnerGraphScope scope,
    PhantomForwardClaim claim,
    PhantomForwardDelivery delivery,
  ) {
    requireOwnerGraphScope(_database, scope, claim.senderId);
    return _attention.recordRequestForwardLapsed(
      senderId: claim.senderId,
      recipientId: delivery.recipientId,
      pendingForwardId: claim.id,
    );
  }
}
