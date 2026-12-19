import 'dart:math' show max;

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../entity/phantom_invite.dart';
import '../exception.dart';
import 'owner_graph_transaction_port.dart';

/// Only input addresses are returned. A null element represents a saved
/// address not present in the selection, including a hash-only contact.
typedef ImportedPerson = ({
  String id,
  String? keyDigest,
  Set<String?> emails,
});

typedef PhantomImportedContact = ({
  String id,
  bool? alreadyOnTentura,
  int? checkedEmailCount,
  int? checkedEmailMask,
});
typedef PhantomImportKey = ({String id, String digest});
typedef PhantomImportChunk = ({
  List<PhantomImportedContact> created,
  Map<int, String> existing,
});
typedef PhantomImportProgress = ({
  DateTime startedAt,
  PhantomImportChunk? chunk,
});

const phantomImportReplayRejected = IdWrongException(
  description: 'Reuse the import operation ID only with the same rows.',
);

abstract interface class PhantomRepositoryPort {
  Future<String?> findForeignOwner(String viewerId, String id);

  Future<String?> readSharedName(
    OwnerGraphScope scope, {
    required String viewerId,
    required String sourceOwnerId,
    required String id,
  });

  Future<void> hideSharedEntry(
    OwnerGraphScope scope,
    String viewerId,
    String id,
  );

  /// Returns whether the viewer's hide row was removed.
  Future<bool> unhideSharedEntry(
    OwnerGraphScope scope,
    String viewerId,
    String id,
  );

  Future<List<({String id, String displayName, String ownerDisplayName})>>
  hiddenSharedEntries(String viewerId);

  Future<String?> findActiveCopy(
    OwnerGraphScope scope,
    String viewerId,
    String sourceId,
  );

  Future<void> rememberCopy(
    OwnerGraphScope scope,
    String viewerId,
    String sourceId,
    String copyId,
  );

  Future<void> recordRemovalRequest(
    OwnerGraphScope scope,
    String askerId,
    String id, {
    required int limit,
  });

  Future<int> countActive(OwnerGraphScope scope, String ownerId);

  Future<int> activePhantomCap(OwnerGraphScope scope, String ownerId);

  Future<void> insert(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
    required String name,
    required String? emoji,
    ConstellationAnchorPosition? position,
  });

  Future<({String name, String? emoji})?> lockOwnedProfile(
    OwnerGraphScope scope,
    String ownerId,
    String id,
  );

  Future<String?> findImportedPerson(
    OwnerGraphScope scope,
    String ownerId,
    List<String> normalizedEmails, {
    String? phantomId,
  });

  Future<List<ImportedPerson>> findImportMatches(
    OwnerGraphScope scope,
    String ownerId,
    Set<String> keyDigests,
    Set<String> emails,
  );

  Future<void> bindImportKey(
    OwnerGraphScope scope,
    String ownerId,
    String id,
    String keyDigest,
  );

  Future<void> saveImportedContactPoints(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
    required ({String normalized, bool keep})? email,
    required String? keptPhone,
  });

  Future<void> deleteExpiredImportChunks(
    OwnerGraphScope scope,
    String ownerId,
  );

  Future<void> sweepExpiredImportChunks();

  Future<PhantomImportProgress?> findImportedChunk(
    OwnerGraphScope scope,
    String ownerId,
    PhantomImportKey key,
    int chunkIndex,
  );

  Future<void> recordImportedChunk(
    OwnerGraphScope scope,
    String ownerId,
    PhantomImportKey key,
    int chunkIndex,
    DateTime startedAt,
    PhantomImportChunk chunk,
  );

  /// Returns false when the caller has no matching person.
  /// Null means the phantom is unavailable to this owner, not an empty set.
  Future<List<String>?> capabilityLabels(String ownerId, String id);

  Future<bool> replaceCapabilityLabels(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
    required List<String> slugs,
  });

  Future<bool> update(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
    required String name,
    required String? emoji,
  });

  /// Reads the committed join status for an owned entry without waiting on
  /// the worker's owner scope.
  Future<String?> findJoiningName({
    required String ownerId,
    required String id,
  });

  /// Locks the owned person's invites and returns their name during a queued
  /// join. The locks remain held until the owner-graph transaction ends.
  Future<String?> lockInvitesAndFindJoiningName(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
  });

  /// Locks all owned invitations in code order before checking for claims.
  Future<List<PhantomInvite>> ensureInvites(
    OwnerGraphScope scope, {
    required String ownerId,
    required List<String> ids,
    required String? requestId,
    required bool createMissing,
  });

  /// Ensures a live invite for an owned, active person. Rotation also requires
  /// a live invite to remove. Returns null if the prerequisites are unmet.
  Future<String?> saveInvite(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
    required bool rotate,
  });

  /// Deletes an owned entry only if it has no accepted invites or merge history.
  Future<bool> delete(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
  });

  /// Records the pair once and returns whether the entry belongs to the owner.
  Future<bool> dismissLinkHint(
    OwnerGraphScope scope, {
    required String ownerId,
    required String phantomId,
    required String userId,
  });
}

extension PhantomActivation on PhantomRepositoryPort {
  Future<int> remainingActiveCapacity(
    OwnerGraphScope scope,
    String ownerId, {
    required int cap,
  }) async => max(0, cap - await countActive(scope, ownerId));

  Future<void> requireActiveCapacity(
    OwnerGraphScope scope,
    String ownerId,
  ) async {
    final cap = await activePhantomCap(scope, ownerId);
    if (await remainingActiveCapacity(scope, ownerId, cap: cap) == 0) {
      throw const PhantomCapReachedException();
    }
  }
}
