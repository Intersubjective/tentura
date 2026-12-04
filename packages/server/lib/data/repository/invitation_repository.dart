import 'package:drift_postgres/drift_postgres.dart';
import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/entity/invitation_entity.dart';
import 'package:tentura_server/domain/entity/phantom_pending_forward.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/invitation_repository_port.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';

import '../database/tentura_db.dart';
import '../mapper/invitation_mapper.dart';
import 'owner_graph_unit_of_work.dart';

@Injectable(
  as: InvitationRepositoryPort,
  env: [
    Environment.dev,
    Environment.prod,
  ],
  order: 1,
)
class InvitationRepository implements InvitationRepositoryPort {
  const InvitationRepository(this._database);

  final TenturaDb _database;

  @override
  Future<InvitationEntity> create({
    required String issuerId,
    required String? addresseeName,
    String? beaconId,
    String? parentForwardEdgeId,
  }) async {
    final row = await _database.managers.invitations.createReturning(
      (o) => o(
        userId: issuerId,
        beaconId: Value.absentIfNull(beaconId),
        parentForwardEdgeId: Value.absentIfNull(parentForwardEdgeId),
        addresseeName: Value(addresseeName),
      ),
    );
    final issuer = await _database.managers.users
        .filter((e) => e.id(issuerId))
        .getSingle();
    final issuerImage = issuer.imageId == null
        ? null
        : await _database.managers.images
              .filter((e) => e.id(issuer.imageId))
              .getSingleOrNull();
    return invitationModelToEntity(
      row,
      issuer: issuer,
      issuerImage: issuerImage,
    );
  }

  @override
  Future<InvitationEntity?> getById({
    required String invitationId,
  }) async {
    final result = await _database.managers.invitations
        .filter((f) => f.id(invitationId))
        .withReferences((p) => p(userId: true, invitedId: true))
        .getSingleOrNull();
    if (result == null) {
      return null;
    }
    final issuer = await result.$2.userId.getSingle();
    final invited = await result.$2.invitedId?.getSingleOrNull();
    final issuerImgId = issuer.imageId;
    final issuerImage = issuerImgId == null
        ? null
        : await _database.managers.images
              .filter((e) => e.id(issuerImgId))
              .getSingleOrNull();
    final invitedImgId = invited?.imageId;
    final invitedImage = invitedImgId == null
        ? null
        : await _database.managers.images
              .filter((e) => e.id(invitedImgId))
              .getSingleOrNull();
    return invitationModelToEntity(
      result.$1,
      issuer: issuer,
      invited: invited,
      issuerImage: issuerImage,
      invitedImage: invitedImage,
    );
  }

  @override
  Future<InvitationEntity> updateAddresseeName({
    required String invitationId,
    required String userId,
    required String addresseeName,
  }) async {
    final rows =
        await (_database.update(_database.invitations)..where(
              (t) =>
                  t.id.equals(invitationId) &
                  t.userId.equals(userId) &
                  t.invitedId.isNull() &
                  t.phantomId.isNull(),
            ))
            .writeReturning(
              InvitationsCompanion(
                addresseeName: Value(addresseeName),
                updatedAt: Value(PgDateTime(DateTime.timestamp())),
              ),
            );
    if (rows.isEmpty) {
      throw IdNotFoundException(id: invitationId);
    }
    return (await getById(invitationId: invitationId))!;
  }

  @override
  Future<bool> deleteById({
    required String invitationId,
    required String userId,
  }) {
    final OwnerGraphTransactionPort ownerGraph = OwnerGraphUnitOfWork(
      _database,
    );
    return ownerGraph.run({userId}, userId, (_) async {
      final deleted = await _database.customWriteReturning(
        r'''
WITH revoked AS (
  DELETE FROM public.invitation
  WHERE id = $1 AND user_id = $2 AND invited_id IS NULL
  RETURNING id, user_id, phantom_id
), lapsed AS (
  UPDATE public.phantom_pending_forward AS forward
  SET state = 'lapsed', lapse_reason = $3, resolved_at = now()
  FROM revoked
  WHERE forward.phantom_id = revoked.phantom_id
    AND forward.sender_id = revoked.user_id
    AND forward.state = 'pending'
  RETURNING forward.beacon_id
)
SELECT revoked.id,
  CASE WHEN affected.beacon_id IS NOT NULL THEN
    public.emit_realtime_entity_change(
      'forward', affected.beacon_id, 'update', ARRAY[revoked.user_id]
    )::text
  END AS forward_invalidation
FROM revoked
LEFT JOIN (SELECT DISTINCT beacon_id FROM lapsed) AS affected ON TRUE
''',
        variables: [
          Variable.withString(invitationId),
          Variable.withString(userId),
          Variable.withString(PhantomForwardLapsed.cancelledByOwner.reason),
        ],
        updates: {_database.invitations, _database.phantomPendingForwards},
      );
      return deleted.isNotEmpty;
    });
  }
}
