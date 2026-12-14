import 'owner_graph_transaction_port.dart';

enum PhantomMergeOrigin {
  inviteNew(1),
  inviteExisting(2),
  manualLink(3);

  const PhantomMergeOrigin(this.code);

  final int code;

  static PhantomMergeOrigin fromCode(int code) => values.firstWhere(
    (origin) => origin.code == code,
    orElse: () =>
        throw ArgumentError.value(code, 'origin', 'Unknown merge origin'),
  );
}

typedef PhantomMergeTarget = ({
  String ownerId,
  String phantomId,
  String userId,
});

typedef PhantomMergeInvitation = ({
  PhantomMergeOrigin origin,
  String? deferredConnectionInviteId,
});

/// An invitation starts a merge. A follow-up has no invitation and is keyed
/// by the ID of the merge whose labels should be copied.
typedef PhantomMergeJobLease = ({
  String id,
  PhantomMergeTarget target,
  PhantomMergeInvitation? invitation,
  String leaseOwner,
  int attempts,
  bool exhausted,
});

typedef PhantomJoinerReview = ({
  List<({String id, String title})> owners,
  List<({String id, String ownerTitle})> pendingProposals,
});

abstract interface class PhantomMergeRepositoryPort {
  /// Locks the owner FK parent before a manual merge locks invitations.
  /// Returns false if the account has already been erased.
  Future<bool> lockOwnerParent(OwnerGraphScope scope, String ownerId);

  /// Locks the owner's entry and distinguishes an inactive entry from one
  /// that no longer exists.
  Future<({String displayName, bool active})?> lockEntry(
    OwnerGraphScope scope,
    PhantomMergeTarget target,
  );

  Future<bool> isInFieldPopulation(
    OwnerGraphScope scope,
    PhantomMergeTarget target,
  );

  /// Persists the guarded merge, its undo record and owner attention event.
  Future<String> merge(
    OwnerGraphScope scope,
    PhantomMergeTarget target, {
    required PhantomMergeOrigin origin,
    required String displayName,
  });

  Future<List<({String id, String ownerId})>> pendingLinkProposals(
    String userId,
  );

  Future<PhantomJoinerReview> joinerReview(String userId);

  /// Applies an answer only while the proposal is pending for this account.
  Future<bool> answerLinkProposal({
    required String id,
    required String userId,
    required bool confirm,
  });

  /// Rejects all pending proposals for [userId] and marks the affected entries.
  /// If any pending proposal is outside [scope], returns those owners without
  /// writing so the caller can acquire the full scope and try again.
  Future<Set<String>> rejectLinkProposalsForRemoval(
    OwnerGraphScope scope, {
    required String userId,
  });

  /// Locks an owned, current merge and returns its ID. Active and orphaned
  /// entries have no undoable merge.
  Future<String?> lockCurrentMerge(
    OwnerGraphScope scope, {
    required String ownerId,
    required String phantomId,
  });

  /// Reverses the current merge locked in [scope].
  Future<void> unmerge(
    OwnerGraphScope scope, {
    required String ownerId,
    required String mergeId,
  });

  Future<List<PhantomMergeJobLease>> claimJobs({
    required String leaseOwner,
    required DateTime now,
  });

  /// Returns null when another writer holds the owner's graph.
  Future<({T value})?> tryInOwnerScope<T>(
    PhantomMergeJobLease job,
    Future<T> Function(OwnerGraphScope scope) body,
  );

  /// Releases only this claim and restores the unspent attempt.
  Future<void> deferBusyJob(
    PhantomMergeJobLease job,
    DateTime retryAt, {
    required bool restoreAttempt,
  });

  Future<bool> lockClaim(OwnerGraphScope scope, PhantomMergeJobLease job);

  Future<void> copyLabels(
    OwnerGraphScope scope,
    PhantomMergeTarget target, {
    required String mergeId,
  });

  Future<void> completeDeferredConnection(
    OwnerGraphScope scope,
    PhantomMergeTarget target, {
    required String invitationId,
  });

  /// A null reason completes the merge. A guard reason skips the job.
  Future<bool> finishJob(
    OwnerGraphScope scope,
    PhantomMergeJobLease job, {
    String? skipReason,
  });

  /// A null retry time records a terminal failure.
  Future<bool> recordJobError(
    OwnerGraphScope scope,
    PhantomMergeJobLease job, {
    required String error,
    required DateTime? retryAt,
  });

  Future<void> recordLinkCard(OwnerGraphScope scope, PhantomMergeJobLease job);
}
