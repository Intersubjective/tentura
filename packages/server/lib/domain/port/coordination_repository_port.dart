import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura_server/domain/entity/gql_public/help_offer_with_coordination_row.dart';

abstract class CoordinationRepositoryPort {
  Future<void> upsertResponse({
    required String beaconId,
    required String offerUserId,
    required String authorUserId,
    required int responseType,
  });

  /// Accept admission rows (Arch §5.3 steps b–d): coordination `useful`, room
  /// admission and the `accept` admission event. [confirmingAuthorId] is the
  /// author or steward. For a [preapprovedShare] the event records the actor
  /// supplying the second confirmation, otherwise it records the confirmer.
  Future<({BeaconStatus status, DateTime? statusChangedAt})> acceptHelpOffer({
    required String beaconId,
    required String offerUserId,
    required String confirmingAuthorId,
    required String actorUserId,
    bool preapprovedShare = false,
  });

  Future<({BeaconStatus status, DateTime? statusChangedAt})> declineHelpOffer({
    required String beaconId,
    required String offerUserId,
    required String actorUserId,
    required String reason,
  });

  Future<({BeaconStatus status, DateTime? statusChangedAt})> removeFromRoom({
    required String beaconId,
    required String offerUserId,
    required String actorUserId,
    required String reason,
  });

  Future<({BeaconStatus status, DateTime? statusChangedAt})>
  beaconStatusSnapshot(
    String beaconId,
  );

  Future<List<HelpOfferWithCoordinationRow>> helpOffersWithCoordination(
    String beaconId, {
    required String viewerId,
  });

  /// Offer user id → `beacon_help_offer_coordination.response_type`.
  /// [coordinationResponseTypeByOfferUserId] of each of [beaconIds], keyed
  /// by beacon id, read in one query.
  Future<Map<String, Map<String, int>>> coordinationResponseTypesByBeaconIds(
    Iterable<String> beaconIds,
  );

  Future<Map<String, int>> coordinationResponseTypeByOfferUserId(
    String beaconId,
  );
}
