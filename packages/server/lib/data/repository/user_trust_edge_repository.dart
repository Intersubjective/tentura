import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/domain/port/meritrank_repository_port.dart';
import 'package:tentura_server/domain/port/user_trust_edge_repository_port.dart';

import '../database/tentura_db.dart';
import 'statement_review_delivery_repository.dart';
import 'trust_removal_guard.dart';

@Injectable(
  as: UserTrustEdgeRepositoryPort,
  env: [Environment.dev, Environment.prod],
  order: 1,
)
class UserTrustEdgeRepository implements UserTrustEdgeRepositoryPort {
  UserTrustEdgeRepository(
    this._db,
    // Kept for DI signature stability; publication is queue-driven.
    // ignore: avoid_unused_constructor_parameters
    MeritrankRepositoryPort meritrank, {
    this._lockStepHook,
  });

  final TenturaDb _db;
  final LockStepHook? _lockStepHook;

  @override
  Future<void> setVoteAmountAndApplyEvidence({
    required String subjectUserId,
    required String objectUserId,
    required int newAmount,
    bool confirmTrustLoss = false,
  }) => _db.withTransaction(
    () => _setVoteAmountCore(
      subjectUserId,
      objectUserId,
      newAmount,
      confirmTrustLoss,
    ),
    actorUserId: subjectUserId,
  );

  @override
  Future<void> setVoteAmountAndApplyEvidenceInTransaction({
    required String subjectUserId,
    required String objectUserId,
    required int newAmount,
    bool confirmTrustLoss = false,
  }) => _setVoteAmountCore(
    subjectUserId,
    objectUserId,
    newAmount,
    confirmTrustLoss,
  );

  @override
  Future<bool> setVoteAmountAndDetectMutualFormationInTransaction({
    required String subjectUserId,
    required String objectUserId,
    required int newAmount,
    bool confirmTrustLoss = false,
  }) async {
    final pair = [subjectUserId, objectUserId]..sort();
    await _db.customStatement(
      r'SELECT pg_advisory_xact_lock(hashtextextended($1, 0))',
      ['${pair.first}|${pair.last}'],
    );
    final previousAmount = await _voteAmount(
      subjectUserId: subjectUserId,
      objectUserId: objectUserId,
    );
    final reverseAmount = await _voteAmount(
      subjectUserId: objectUserId,
      objectUserId: subjectUserId,
    );
    await _setVoteAmountCore(
      subjectUserId,
      objectUserId,
      newAmount,
      confirmTrustLoss,
    );
    return previousAmount <= 0 && newAmount > 0 && reverseAmount > 0;
  }

  Future<void> _setVoteAmountCore(
    String subjectUserId,
    String objectUserId,
    int newAmount,
    bool confirmTrustLoss,
  ) async {
    if (newAmount <= 0) {
      await lockTrustRemovalVotes(_db, subjectUserId, objectUserId);
    }
    // A direct block can remove an automatic vote. Lock an existing vote
    // through the update that makes it an explicit vote.
    final existing = await _db
        .customSelect(
          r'''
SELECT amount, from_existing_invite FROM public.vote_user
WHERE subject = $1 AND object = $2
FOR UPDATE
''',
          variables: [
            Variable<String>(subjectUserId),
            Variable<String>(objectUserId),
          ],
        )
        .getSingleOrNull();
    // An invitation can insert the first pair after the ordered locks found
    // nothing. Check only after locking the exact vote we are about to update.
    if (newAmount <= 0 && existing != null) {
      await checkLockedTrustRemoval(
        _db,
        subjectUserId,
        objectUserId,
        confirmed: confirmTrustLoss,
      );
    }
    final voteChanged = (existing?.read<int>('amount') ?? 0) != newAmount;

    if (voteChanged && existing == null) {
      await _db.managers.voteUsers.create(
        (o) => o(
          subject: subjectUserId,
          object: objectUserId,
          amount: newAmount,
        ),
      );
    } else if (voteChanged ||
        existing?.read<bool>('from_existing_invite') == true) {
      await _db.managers.voteUsers
          .filter(
            (v) => v.subject.id(subjectUserId) & v.object.id(objectUserId),
          )
          .update((o) => o(amount: Value(newAmount)));
    }

    await _lockStepHook?.pause(LockStepHook.votesAfterVoteWrite);

    // Reconcile stale projections even when the requested vote is unchanged.
    await _db.customStatement(
      r'SELECT public.trust_project_pair($1, $2)',
      [subjectUserId, objectUserId],
    );
    await StatementReviewDeliveryRepository(
      _db,
    ).reconcile([subjectUserId, objectUserId]);
  }

  Future<int> _voteAmount({
    required String subjectUserId,
    required String objectUserId,
  }) async {
    final vote = await _db.managers.voteUsers
        .filter(
          (row) => row.subject.id(subjectUserId) & row.object.id(objectUserId),
        )
        .getSingleOrNull();
    return vote?.amount ?? 0;
  }
}
