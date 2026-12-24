import 'package:tentura_root/domain/entity/beacon_status.dart';

/// Persistence helpers for the account-erasure transaction (§4.5).
abstract class UserErasurePort {
  /// Published, non-draft beacons owned by [userId], ordered by id.
  Future<List<OwnedPublishedBeaconRow>> listOwnedPublishedBeacons({
    required String userId,
  });

  /// Private draft beacon ids owned by [userId], ordered by id.
  Future<List<String>> listOwnedDraftBeaconIds({required String userId});

  /// Clears personal content/media metadata on an owned published row already
  /// transitioned to deleted. Returns image ids whose rows were removed and
  /// must be GC-enqueued only after the surrounding transaction commits.
  Future<List<String>> scrubDeletedOwnedBeaconContent({
    required String beaconId,
    required String ownerId,
  });

  /// Hard-deletes a private draft and dependent rows. Returns image ids for
  /// post-commit GC enqueue (same contract as [scrubDeletedOwnedBeaconContent]).
  Future<List<String>> hardDeleteOwnedDraftBeacon({
    required String beaconId,
    required String ownerId,
  });

  /// Set-based counterpart for one bounded chunk of deleted published rows.
  Future<List<String>> scrubDeletedOwnedBeaconContents({
    required List<String> beaconIds,
    required String ownerId,
  });

  /// Set-based counterpart for one bounded chunk of private drafts.
  Future<List<String>> hardDeleteOwnedDraftBeacons({
    required List<String> beaconIds,
    required String ownerId,
  });

  /// Deletes user-scoped capability-event rows that must be scrubbed before
  /// the account row is removed. (The review-era rows this used to
  /// cover went away with their tables in m0203.)
  Future<void> deleteUserScopedEvaluationAndCapabilityRows({
    required String userId,
  });

  /// Removes ordinary (non-system) room messages authored by [userId]. System
  /// hierarchy notices keep their rows and rely on `author_id` SET NULL.
  /// Queues unreferenced message media and detaches shared photos owned by
  /// [userId] so surviving references keep their original storage object.
  Future<void> deleteOrdinaryRoomMessagesAuthoredByUser({
    required String userId,
  });

  /// Deletes the images still owned by [userId] and returns their ids for GC.
  Future<List<String>> deleteOwnedImageRows({required String userId});
}

final class OwnedPublishedBeaconRow {
  const OwnedPublishedBeaconRow({
    required this.beaconId,
    required this.status,
  });

  final String beaconId;
  final BeaconStatus status;
}
