import 'agent_operation_port.dart';
import 'owner_graph_transaction_port.dart';

typedef OnboardingPoint = ({double x, double y});

/// What a run recorded for one item, as the baseline its next resume checks
/// the owner's current state against. Digests keep link codes and note text
/// out of the run record.
typedef OnboardingItemRecord = ({
  String? personId,
  String? invitationDigest,
  List<String>? tagIds,
  String? noteDigest,
  bool arranged,
  OnboardingPoint? anchor,
  String? reportDigest,
  int changedRevision,
});

const OnboardingItemRecord onboardingNewItem = (
  personId: null,
  invitationDigest: null,
  tagIds: null,
  noteDigest: null,
  arranged: false,
  anchor: null,
  reportDigest: null,
  changedRevision: 0,
);

typedef OnboardingRunSnapshot = ({
  int revision,
  String? postId,
  String? postDigest,
  Map<String, OnboardingItemRecord> items,
});

sealed class OnboardingRunClaim {
  const OnboardingRunClaim();
}

/// Another call is still writing this run.
final class OnboardingRunBusy extends OnboardingRunClaim {
  const OnboardingRunBusy(this.revision, this.retryAfterSeconds);
  final int revision;
  final int retryAfterSeconds;
}

final class OnboardingRunClaimed extends OnboardingRunClaim {
  const OnboardingRunClaimed(this.snapshot, this.fence);

  final OnboardingRunSnapshot snapshot;

  /// This claim's lease fence: a later claim takes a greater one.
  final int fence;
}

typedef OnboardingPhantomView = ({
  String? mergedUserId,
  bool merged,
  bool joining,
  String? liveCode,
  String? acceptedCode,
});

/// The owner's current, authorized state of the run's people. Another
/// owner's person is simply absent.
typedef OnboardingOwnerView = ({
  Map<String, OnboardingPhantomView> phantoms,
  Set<String> accounts,
  Map<String, String> notes,
  Map<String, Set<String>> memberships,
  Map<String, OnboardingPoint> anchors,
});

typedef OnboardingSettled = ({int revision, Map<String, int> changedRevisions});

abstract interface class OnboardingRunRepositoryPort {
  /// Reads the checkpoint without taking a lease or creating missing items.
  Future<OnboardingRunSnapshot> readSnapshot(
    String ownerId,
    String runDigest,
    Iterable<String> itemDigests,
  );

  /// Takes the run's lease under the next fence and adds the missing item
  /// rows.
  Future<OnboardingRunClaim> claim(
    OwnerGraphScope scope, {
    required String ownerId,
    required String runDigest,
    required Iterable<String> itemDigests,
    required DateTime now,
    required Duration lease,
  });

  /// Extends the lease while [fence] still holds it, even past its expiry.
  /// Throws [AgentOperationStaleFence] once another call claimed the run.
  Future<void> renew(
    OwnerGraphScope scope, {
    required String ownerId,
    required String runDigest,
    required int fence,
    required DateTime until,
  });

  Future<void> recordItem(
    OwnerGraphScope scope, {
    required String ownerId,
    required String runDigest,
    required String itemDigest,
    String? personId,
    String? invitationDigest,
    List<String>? tagIds,
    String? noteDigest,
  });

  Future<void> recordArranged(
    OwnerGraphScope scope, {
    required String ownerId,
    required String runDigest,
    required Map<String, OnboardingPoint?> anchors,
  });

  Future<void> recordPost(
    OwnerGraphScope scope, {
    required String ownerId,
    required String runDigest,
    required String postId,
    required String postDigest,
  });

  /// Stores each item's report digest, moves the revision on if any of them
  /// changed, and releases the lease.
  Future<OnboardingSettled> settle(
    OwnerGraphScope scope, {
    required String ownerId,
    required String runDigest,
    required Map<String, String> reportDigests,
  });

  /// Releases the lease only while [fence] still holds it.
  Future<void> release(
    OwnerGraphScope scope, {
    required String ownerId,
    required String runDigest,
    required int fence,
  });

  Future<OnboardingOwnerView> readOwnerView(
    String ownerId,
    Iterable<String> personIds,
  );

  /// The owner's own Post, or null when it no longer exists.
  Future<({String body, bool published})?> readPost(
    String ownerId,
    String postId,
  );
}
