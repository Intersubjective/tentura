import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';

import '../entity/leased_job_retry.dart';
import '../entity/phantom_pending_forward.dart';
import '../exception.dart';
import '../port/lock_step_hook.dart';
import '../port/owner_graph_transaction_port.dart';
import '../port/phantom_merge_repository_port.dart';
import '../port/phantom_pending_forward_repository_port.dart';
import '../port/phantom_repository_port.dart';
import '../port/user_block_repository_port.dart';
import 'phantom_forward_delivery_case.dart';

sealed class PhantomMergeResult {}

final class PhantomMerged implements PhantomMergeResult {
  const PhantomMerged(this.mergeId, [this._claimedForwards = const []]);

  final String mergeId;
  final List<PhantomForwardClaim> _claimedForwards;
}

enum PhantomMergeGuardFailure implements PhantomMergeResult {
  deleted,
  inactive,
  self,
  blocked;

  String get reason => name;
}

@lazySingleton
final class PhantomMergeCase {
  const PhantomMergeCase(
    this._ownerGraph,
    this._phantoms,
    this._merges,
    this._blocks,
    this._pendingForwards,
    this._forwardDelivery,
    this._logger, {
    this._lockStepHook,
  });

  final OwnerGraphTransactionPort _ownerGraph;
  final PhantomRepositoryPort _phantoms;
  final PhantomMergeRepositoryPort _merges;
  final UserBlockRepositoryPort _blocks;
  final PhantomPendingForwardRepositoryPort _pendingForwards;
  final PhantomForwardDeliveryCase _forwardDelivery;
  final Logger _logger;
  final LockStepHook? _lockStepHook;

  Future<bool> link({
    required String ownerId,
    required String phantomId,
    required String userId,
  }) async {
    final result = await merge(
      ownerId: ownerId,
      phantomId: phantomId,
      userId: userId,
    );
    return switch (result) {
      PhantomMerged() => true,
      PhantomMergeGuardFailure() => throw IdNotFoundException(id: phantomId),
    };
  }

  Future<List<String>> pendingLinkProposalIds(String userId) async => [
    for (final proposal in await _merges.pendingLinkProposals(userId))
      proposal.id,
  ];

  Future<PhantomJoinerReview> joinerReview(String userId) =>
      _merges.joinerReview(userId);

  static final _linkProposalId = RegExp(r'^LP[0-9a-f]{12}$');

  Future<bool> answerLinkProposal({
    required String id,
    required String userId,
    required bool confirm,
  }) async {
    if (!_linkProposalId.hasMatch(id) ||
        !await _merges.answerLinkProposal(
          id: id,
          userId: userId,
          confirm: confirm,
        )) {
      throw const IdNotFoundException(description: 'Link proposal not found');
    }
    return true;
  }

  Future<bool> removeFromMaps(String userId) async {
    final pending = await _merges.pendingLinkProposals(userId);
    final owners = {for (final proposal in pending) proposal.ownerId};
    while (owners.isNotEmpty) {
      // Owner invalidations must omit the requesting account's identity.
      final unlockedOwners = await _ownerGraph.run(
        owners,
        '',
        (scope) => _merges.rejectLinkProposalsForRemoval(scope, userId: userId),
      );
      if (unlockedOwners.isEmpty) break;
      // Acquire the expanded set in order in a fresh transaction.
      owners.addAll(unlockedOwners);
    }
    return true;
  }

  Future<bool> unmerge({
    required String ownerId,
    required String phantomId,
    String? mergeId,
  }) => _ownerGraph.run({ownerId}, ownerId, (scope) async {
    final currentMergeId = await _merges.lockCurrentMerge(
      scope,
      ownerId: ownerId,
      phantomId: phantomId,
    );
    if (currentMergeId == null ||
        (mergeId != null && mergeId != currentMergeId)) {
      throw IdNotFoundException(id: phantomId);
    }
    await _lockStepHook?.pause(LockStepHook.unmergeAfterCurrentMerge);
    await _phantoms.requireActiveCapacity(scope, ownerId);
    await _merges.unmerge(scope, ownerId: ownerId, mergeId: currentMergeId);
    return true;
  });

  /// An owner selecting a person from their Field omits [origin]. An explicit
  /// origin runs the merge engine for an already authorized target.
  Future<PhantomMergeResult> merge({
    required String ownerId,
    required String phantomId,
    required String userId,
    int? origin,
  }) async {
    final authorizedOrigin = origin == null
        ? null
        : PhantomMergeOrigin.fromCode(origin);
    final target = (ownerId: ownerId, phantomId: phantomId, userId: userId);
    final result = await _ownerGraph.run({ownerId}, ownerId, (scope) async {
      final result = await _mergeInScope(scope, target, authorizedOrigin);
      return result == PhantomMergeGuardFailure.deleted
          ? PhantomMergeGuardFailure.inactive
          : result;
    });
    await _deliverMergedForwards(result);
    return result;
  }

  Future<PhantomMergeResult> _mergeInScope(
    OwnerGraphScope scope,
    PhantomMergeTarget target,
    PhantomMergeOrigin? authorizedOrigin,
  ) async {
    final (:ownerId, :phantomId, :userId) = target;
    final origin = authorizedOrigin ?? PhantomMergeOrigin.manualLink;
    if (origin == PhantomMergeOrigin.manualLink) {
      // Erasure locks the owner before cascading to their invitations.
      if (!await _merges.lockOwnerParent(scope, ownerId)) {
        return PhantomMergeGuardFailure.deleted;
      }
      final joiningName = await _phantoms.lockInvitesAndFindJoiningName(
        scope,
        ownerId: ownerId,
        id: phantomId,
      );
      if (joiningName != null) throw PhantomJoiningException(joiningName);
      await _lockStepHook?.pause(LockStepHook.manualLinkAfterInvites);
    }

    final entry = await _merges.lockEntry(scope, target);
    if (entry == null) return PhantomMergeGuardFailure.deleted;
    if (!entry.active) return PhantomMergeGuardFailure.inactive;
    if (userId == ownerId) return PhantomMergeGuardFailure.self;
    if (await _blocks.isBlockedPair(a: ownerId, b: userId)) {
      return PhantomMergeGuardFailure.blocked;
    }
    if (authorizedOrigin == null &&
        !await _merges.isInFieldPopulation(scope, target)) {
      throw IdNotFoundException(id: userId);
    }

    final mergeId = await _merges.merge(
      scope,
      target,
      origin: origin,
      displayName: entry.displayName,
    );
    if (origin == PhantomMergeOrigin.manualLink &&
        await _blocks.isBlockedPair(a: ownerId, b: userId)) {
      await _pendingForwards.lapseBlocked(
        scope,
        phantomId: phantomId,
        senderId: ownerId,
      );
      return PhantomMerged(mergeId);
    }
    final claimedForwards = await _pendingForwards.assignForMerge(
      scope,
      phantomId: phantomId,
      senderId: ownerId,
      mergeId: mergeId,
      recipientId: userId,
      source: origin == PhantomMergeOrigin.manualLink
          ? PhantomForwardDeliverySource.manualOffer
          : PhantomForwardDeliverySource.inviteClaim,
    );
    return PhantomMerged(mergeId, claimedForwards);
  }

  Future<void> runDue({
    required String leaseOwner,
    required DateTime Function() clock,
  }) async {
    final jobs = await _merges.claimJobs(leaseOwner: leaseOwner, now: clock());
    for (final job in jobs) {
      if (job.exhausted) {
        // The final claimant died before recording an outcome.
        await _recordError(job, 'Final attempt lease expired', null, clock);
        continue;
      }
      final ({PhantomMergeResult? value})? result;
      try {
        result = await _runJob(job);
      } on Object catch (error, stackTrace) {
        await _recordError(job, error, stackTrace, clock);
        continue;
      }
      if (result == null) {
        await _deferBusyJob(job, clock);
      } else {
        await _deliverMergedForwards(result.value);
      }
    }
  }

  Future<void> _deferBusyJob(
    PhantomMergeJobLease job,
    DateTime Function() clock, {
    bool restoreAttempt = true,
  }) => _merges.deferBusyJob(
    job,
    clock().add(const Duration(seconds: 30)),
    restoreAttempt: restoreAttempt,
  );

  Future<void> _deliverMergedForwards(PhantomMergeResult? result) async {
    if (result is PhantomMerged) {
      await _forwardDelivery.deliver(result._claimedForwards);
    }
  }

  Future<({PhantomMergeResult? value})?> _runJob(PhantomMergeJobLease job) =>
      _merges.tryInOwnerScope(job, (scope) async {
        final invitation = job.invitation;
        if (invitation != null) {
          await _lockStepHook?.pause(LockStepHook.mergeAfterScope);
        }
        if (!await _merges.lockClaim(scope, job)) return null;
        final PhantomMergeResult? result;
        if (invitation == null) {
          await _merges.copyLabels(scope, job.target, mergeId: job.id);
          result = null;
        } else {
          result = await _runInvitation(scope, job.target, invitation);
        }
        final finished = await _merges.finishJob(
          scope,
          job,
          skipReason: switch (result) {
            PhantomMerged() || null => null,
            PhantomMergeGuardFailure() => result.reason,
          },
        );
        if (!finished) {
          throw StateError('Could not complete phantom merge job ${job.id}');
        }
        if (result == PhantomMergeGuardFailure.self ||
            result == PhantomMergeGuardFailure.blocked) {
          await _merges.recordLinkCard(scope, job);
        }
        return result;
      });

  Future<PhantomMergeResult> _runInvitation(
    OwnerGraphScope scope,
    PhantomMergeTarget target,
    PhantomMergeInvitation invitation,
  ) async {
    final connectionInviteId = invitation.deferredConnectionInviteId;
    if (_blocks case final UserBlockWriteLocks locks
        when connectionInviteId != null) {
      await locks.lockInviteSender(target.ownerId);
    }
    final result = await _mergeInScope(scope, target, invitation.origin);
    if (result == PhantomMergeGuardFailure.blocked) {
      await _pendingForwards.lapseBlocked(
        scope,
        phantomId: target.phantomId,
        senderId: target.ownerId,
      );
    } else if (result is PhantomMerged && connectionInviteId != null) {
      await _merges.completeDeferredConnection(
        scope,
        target,
        invitationId: connectionInviteId,
      );
    }
    return result;
  }

  Future<void> _recordError(
    PhantomMergeJobLease job,
    Object error,
    StackTrace? stackTrace,
    DateTime Function() clock,
  ) async {
    final terminal = job.attempts >= kLeasedJobMaxAttempts;
    final retryAt = terminal
        ? null
        : clock().add(leasedJobRetryBackoff(job.attempts));
    final recorded = await _merges.tryInOwnerScope(job, (scope) async {
      final updated = await _merges.recordJobError(
        scope,
        job,
        error: error.toString(),
        retryAt: retryAt,
      );
      if (updated && terminal && job.invitation != null) {
        await _merges.recordLinkCard(scope, job);
      }
      return updated;
    });
    if (recorded == null) {
      await _deferBusyJob(job, clock, restoreAttempt: false);
      return;
    }
    if (recorded.value && terminal) {
      _logger.severe(
        'Phantom merge job ${job.id} exhausted its attempts',
        error,
        stackTrace,
      );
    }
  }
}
