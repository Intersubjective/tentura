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

sealed class _MergeGuard {}

final class _MergeAllowed implements _MergeGuard {
  const _MergeAllowed(this.displayName);

  final String displayName;
}

enum PhantomMergeGuardFailure implements PhantomMergeResult, _MergeGuard {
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

  /// An owner linking an entry from their Field proposes the link. The entry
  /// merges only when the account answers «That's me».
  Future<bool> link({
    required String ownerId,
    required String phantomId,
    required String userId,
  }) async {
    final target = (ownerId: ownerId, phantomId: phantomId, userId: userId);
    final guard = await _ownerGraph.run({ownerId}, ownerId, (scope) async {
      final guard = await _guardMerge(scope, target, null);
      if (guard is _MergeAllowed) await _merges.propose(scope, target);
      return guard;
    });
    if (guard is PhantomMergeGuardFailure) {
      throw IdNotFoundException(id: phantomId);
    }
    return true;
  }

  Future<List<String>> pendingLinkProposalIds(String userId) =>
      _merges.pendingLinkProposalIds(userId);

  Future<PhantomJoinerReview> joinerReview(String userId) =>
      _merges.joinerReview(userId);

  /// Acknowledges the shown part of the review so it stops prompting until a
  /// new proposal or owner appears. Ids no longer in the review are dropped.
  Future<bool> acknowledgeJoinerReview({
    required String userId,
    required Set<String> proposalIds,
    required Set<String> ownerIds,
    bool dismissProposals = false,
  }) async {
    final review = await _merges.joinerReview(userId);
    if (dismissProposals &&
        (!review.pendingProposals
                .map((p) => p.id)
                .toSet()
                .containsAll(proposalIds) ||
            !review.owners.map((o) => o.id).toSet().containsAll(ownerIds))) {
      throw const IdNotFoundException();
    }
    await _merges.acknowledgeJoinerReview(
      userId,
      dismissProposals: dismissProposals,
      proposalIds: {
        for (final proposal in review.pendingProposals)
          if (proposalIds.contains(proposal.id)) proposal.id,
      },
      ownerIds: {
        for (final owner in review.owners)
          if (ownerIds.contains(owner.id)) owner.id,
      },
    );
    return true;
  }

  static final _linkProposalId = RegExp(r'^LP[0-9a-f]{12}$');

  /// «That's me» merges the entry for its owner; «Not me» leaves it a
  /// placeholder.
  Future<bool> answerLinkProposal({
    required String id,
    required String userId,
    required bool confirm,
    Future<void> Function()? beforeCommit,
  }) async {
    const notFound = IdNotFoundException(
      description: 'Link proposal not found',
    );
    final ownerId = _linkProposalId.hasMatch(id)
        ? await _merges.linkProposalOwner(id: id, userId: userId)
        : null;
    if (ownerId == null) throw notFound;
    // Owner invalidations must omit the answering account's identity.
    final answer = await _ownerGraph.run({ownerId}, '', (scope) async {
      final proposal = await _merges.lockLinkProposal(
        scope,
        ownerId: ownerId,
        id: id,
        userId: userId,
      );
      if (proposal == null) return null;
      if (confirm && proposal.mergeId == null) {
        final merged = await _mergeInScope(
          scope,
          proposal.target,
          PhantomMergeOrigin.manualLink,
        );
        if (merged is PhantomMerged) await beforeCommit?.call();
        return (merged: merged);
      }
      await _merges.settleLinkProposal(
        scope,
        ownerId: ownerId,
        id: id,
        confirmed: confirm,
      );
      // A proposal stored before m0399 already carries its merge.
      final mergeId = proposal.mergeId;
      if (!confirm && mergeId != null) {
        await _merges.unmerge(scope, ownerId: ownerId, mergeId: mergeId);
      }
      await beforeCommit?.call();
      return (merged: null);
    });
    if (answer == null || answer.merged is PhantomMergeGuardFailure) {
      throw notFound;
    }
    await _deliverMergedForwards(answer.merged);
    return true;
  }

  Future<bool> removeFromMaps(
    String userId, {
    Future<void> Function()? beforeCommit,
  }) async {
    final owners = <String>{};
    while (true) {
      // Owner invalidations must omit the requesting account's identity.
      final unlockedOwners = await _ownerGraph.run(
        Set.of(owners),
        '',
        (scope) async {
          final missing = await _merges.removeFromMaps(scope, userId: userId);
          if (missing.isEmpty) await beforeCommit?.call();
          return missing;
        },
      );
      if (unlockedOwners.isEmpty) return true;
      // Acquire the expanded set in order in a fresh transaction.
      owners.addAll(unlockedOwners);
    }
  }

  Future<bool> unmerge({
    bool confirmTrustLoss = false,
    required String ownerId,
    required String phantomId,
    String? mergeId,
  }) => _ownerGraph.run({ownerId}, ownerId, (scope) async {
    final currentMergeId = await _merges.lockCurrentMerge(
      scope,
      ownerId: ownerId,
      phantomId: phantomId,
    );
    if (currentMergeId == null &&
        mergeId == null &&
        await _merges.withdrawLinkProposal(
          scope,
          ownerId: ownerId,
          phantomId: phantomId,
        )) {
      // Unlinking a link the account has not answered yet withdraws it.
      return true;
    }
    if (currentMergeId == null ||
        (mergeId != null && mergeId != currentMergeId)) {
      throw IdNotFoundException(id: phantomId);
    }
    await _lockStepHook?.pause(LockStepHook.unmergeAfterCurrentMerge);
    await _merges.unmerge(
      scope,
      ownerId: ownerId,
      mergeId: currentMergeId,
      confirmTrustLoss: confirmTrustLoss,
    );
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
    final String displayName;
    switch (await _guardMerge(scope, target, authorizedOrigin)) {
      case final PhantomMergeGuardFailure failure:
        return failure;
      case _MergeAllowed(displayName: final name):
        displayName = name;
    }
    final (:ownerId, :phantomId, :userId) = target;
    final origin = authorizedOrigin ?? PhantomMergeOrigin.manualLink;
    final mergeId = await _merges.merge(
      scope,
      target,
      origin: origin,
      displayName: displayName,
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

  /// Checks a merge, or the manual link that proposes one. [authorizedOrigin]
  /// is null when the owner picks the account from their Field.
  Future<_MergeGuard> _guardMerge(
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
    return _MergeAllowed(entry.displayName);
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
        // Drain legacy label jobs without copying anything into the account.
        final result = invitation == null
            ? null
            : await _runInvitation(scope, job.target, invitation);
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
