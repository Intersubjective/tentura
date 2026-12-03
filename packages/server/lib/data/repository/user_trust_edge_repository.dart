import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/domain/port/meritrank_repository_port.dart';
import 'package:tentura_server/domain/port/user_trust_edge_repository_port.dart';
import 'package:tentura_server/domain/port/witness_window_port.dart';

import '../database/tentura_db.dart';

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
    // Kept for DI signature stability; unused.
    // ignore: avoid_unused_constructor_parameters
    WitnessWindowPort? witnessWindow,
    this._lockStepHook,
  });

  final TenturaDb _db;
  final LockStepHook? _lockStepHook;

  @override
  Future<void> setVoteAmountAndApplyEvidence({
    required String subjectUserId,
    required String objectUserId,
    required int newAmount,
  }) => _db.withTransaction(
    () => _setVoteAmountCore(subjectUserId, objectUserId, newAmount),
    actorUserId: subjectUserId,
  );

  @override
  Future<void> setVoteAmountAndApplyEvidenceInTransaction({
    required String subjectUserId,
    required String objectUserId,
    required int newAmount,
  }) => _setVoteAmountCore(subjectUserId, objectUserId, newAmount);

  @override
  Future<bool> setVoteAmountAndDetectMutualFormationInTransaction({
    required String subjectUserId,
    required String objectUserId,
    required int newAmount,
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
    await _setVoteAmountCore(subjectUserId, objectUserId, newAmount);
    return previousAmount <= 0 && newAmount > 0 && reverseAmount > 0;
  }

  @override
  Future<void> forceRefreshStar(String sourceUserId) async {
    await _db
        .customSelect(
          r'SELECT trust_resync_source($1)',
          variables: [Variable<String>(sourceUserId)],
        )
        .getSingle();
  }

  Future<void> _setVoteAmountCore(
    String subjectUserId,
    String objectUserId,
    int newAmount,
  ) async {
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
