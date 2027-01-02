@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/people_tag_consts.dart';
import 'package:tentura_server/data/database/postgres_advisory_lock.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/service/lock_step_hook.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/entity/phantom_pending_forward.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_wake_port.dart';
import 'package:tentura_server/domain/port/trust_ledger_port.dart';
import 'package:tentura_server/domain/trust/ledger_evidence.dart';
import 'package:tentura_server/domain/trust/trust_evidence_kind.dart';
import 'package:tentura_server/domain/use_case/constellation_anchor_case.dart';
import 'package:tentura_server/domain/use_case/contact_case.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/people_tags_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_forward_delivery_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/domain/use_case/phantom_tie_case.dart';
import 'package:tentura_server/domain/use_case/user_block_case.dart';
import 'package:tentura_server/domain/use_case/user_erasure_case.dart';
import 'package:tentura_server/domain/use_case/user_trust_edge_case.dart';
import 'package:test/test.dart';

import '../../../tool/lock_gate/scenario_registry.dart' as lock_gate;
import '../../support/disposable_pg_target.dart';
import '../../support/invite_unlink_fixture.dart';
import '../../support/ledger_pair_checkpoint.dart';
import '../../support/lock_step_hook_contract.dart';
import '../../support/mocks/barrier_lock_step_hook.dart';
import '../../support/owner_graph_contention.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/post_forward_delivery_fixture.dart'
    show PostDeliveryFixture;
import '../../support/post_pending_forward_pg_fixture.dart';
import '../../support/session_database_di_harness.dart';

const _acceptPoint = 'accept.afterClaim';
const _mergePoint = 'merge.afterScope';
const _blockPoint = 'block.afterCleanup';

// For each exclusion, name the covering lock-gate scenario in a comment.
// The value is its full name in the scenario registry.
const _checkpointsCoveredByLockGate = <String, String>{
  // erasure_anchor_set_null_vs_cursor pauses erasure at the FK SET NULL trigger.
  LockStepHook.erasureAnchorBeforeCursor:
      '${lock_gate.erasureAnchorScenario}: '
      'anchor batch@${LockStepHook.anchorAfterCursor} → '
      'account erasure@${LockStepHook.erasureAnchorBeforeCursor}',
};

final _lockUnavailable = throwsA(
  isA<ServerException>().having((error) => error.code, 'SQLSTATE', '55P03'),
);

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_LOCK_STEP_TRANSACTIONS_TEST_DB',
    defaultNamePrefix: 'tentura_test_lock_step',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);

  group('Pausing real PostgreSQL transactions', () {
    late _Fixture fixture;
    LockStepHook? testHook;

    setUpAll(() async {
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      await enforceOwnerScope(session);
      fixture = _Fixture(session.writer);

      try {
        await configureLockStepTestGraph();
        testHook = resolveLockStepHook();
      } finally {
        await resetLockStepGraph();
      }
    });

    setUp(() => fixture.reset());
    tearDown(resetLockStepGraph);

    Future<BarrierLockStepHook> configureBarrierGraph() async {
      final hook = requireLockStepHook<BarrierLockStepHook>(
        testHook,
        graph: 'The test DI graph',
      );
      getIt.registerSingleton<LockStepHook>(hook);
      await configureSessionDatabaseTestGraph(target.databaseEnv);
      expect(
        resolveLockStepHook(),
        same(hook),
        reason: 'The real repositories must use the barrier from test DI.',
      );
      return hook;
    }

    test(
      'an invite claim keeps its row locked and uncommitted until release',
      () async {
        // Verify the real accept fixture before requiring the test binding.
        await configureSessionDatabaseTestGraph(target.databaseEnv);
        final control = await fixture.prepare(LockStepPath.accept);
        expect(await control.read(), control.before);
        await control.run().timeout(ownerGraphWriteLimit);
        expect(await control.read(), control.after);
        await resetLockStepGraph();
        await fixture.reset();

        final barrier = await configureBarrierGraph();
        final accept = await fixture.prepare(LockStepPath.accept);
        final pending = _Pending(barrier, _acceptPoint, accept);
        try {
          await pending.expectReached();
          expect(
            await accept.read(),
            accept.before,
            reason: 'The other connection must see no claim, job or votes.',
          );
          expect(
            pending.completed,
            isFalse,
            reason: 'Accept must stay pending until the claim is released.',
          );
          await expectLater(accept.probeLock!(), _lockUnavailable);
        } finally {
          pending.release();
          await pending.finish();
        }
        await pending.expectCommitted();
        await accept.probeLock!();
      },
    );

    test(
      'a merge job keeps its first scope lock until its link and done state commit',
      () async {
        final barrier = await configureBarrierGraph();
        final merge = await fixture.prepare(LockStepPath.merge);
        final probeScope =
            merge.probeLock ?? fail('The merge needs an owner scope probe.');
        await _checkPause(
          fixture,
          barrier,
          _mergePoint,
          merge,
          probeLock: probeScope,
        );
      },
    );

    test('a block and its contact cleanup commit only after release', () async {
      final barrier = await configureBarrierGraph();
      await _checkPause(
        fixture,
        barrier,
        _blockPoint,
        await fixture.prepare(LockStepPath.block),
      );
    });

    const points = LockStepHook.points;
    test('the registry selects a real write scenario for every path', () {
      expect(
        points.map(pathForLockStep).toSet(),
        unorderedEquals(LockStepPath.values),
      );
    });

    bool waitsBeforeSnapshot(String point) =>
        point == LockStepHook.anchorBeforeScopeAttempt ||
        point == LockStepHook.anchorAfterScopeWait;

    Future<void> checkPoint(BarrierLockStepHook barrier, String point) async {
      final scenario = await fixture.prepare(
        pathForLockStep(point),
        barrier: barrier,
        checkpoint: point,
      );
      await _checkPause(
        fixture,
        barrier,
        point,
        scenario,
        openTransactionsWhilePaused: waitsBeforeSnapshot(point) ? 0 : 1,
        probeLock: scenario.probeLock,
        lockIsHeldWhilePaused: point != LockStepHook.anchorBeforeScopeAttempt,
      );
    }

    const erasurePoint = LockStepHook.erasureAnchorBeforeCursor;
    final registeredPoints = <String>[];
    for (final point in points) {
      if (point == erasurePoint) continue;
      if (_checkpointsCoveredByLockGate.containsKey(point)) continue;
      registeredPoints.add(point);
      test(
        waitsBeforeSnapshot(point)
            ? 'the write waits before opening its snapshot at $point'
            : 'the transaction stays open and commits after release at $point',
        () async => checkPoint(await configureBarrierGraph(), point),
      );
    }

    final erasureRunsHere = !_checkpointsCoveredByLockGate.containsKey(
      erasurePoint,
    );
    if (erasureRunsHere) registeredPoints.add(erasurePoint);
    test(
      'every checkpoint is accounted for and erasure stays pending until released',
      () async {
        expect(
          [...registeredPoints, ..._checkpointsCoveredByLockGate.keys],
          unorderedEquals(points.toSet()),
        );
        for (final MapEntry(key: point, value: name)
            in _checkpointsCoveredByLockGate.entries) {
          final scenario = lock_gate.scenarios[name];
          expect(
            scenario,
            isNotNull,
            reason: 'Missing lock-gate scenario $name.',
          );
          expect(
            [scenario!.first.checkpoint, scenario.second.checkpoint],
            contains(point),
            reason: '$name must exercise $point.',
          );
        }

        if (!erasureRunsHere) return;
        final barrier = await configureBarrierGraph();
        try {
          await checkPoint(barrier, erasurePoint);
        } finally {
          final unarmedErasure = await fixture.prepare(
            LockStepPath.erasure,
            checkpoint: erasurePoint,
          );
          expect(await unarmedErasure.read(), unarmedErasure.before);
          await unarmedErasure.run().timeout(ownerGraphWriteLimit);
          expect(await unarmedErasure.read(), isEmpty);
          expect(await fixture.openTransactions(), isEmpty);
        }
      },
    );

    test(
      'releasing one of two paused transactions commits only that one',
      () async {
        final barrier = await configureBarrierGraph();
        final accept = await fixture.prepare(LockStepPath.accept);
        final block = await fixture.prepare(LockStepPath.block);
        final first = _Pending(barrier, _acceptPoint, accept);
        try {
          final second = _Pending(barrier, _blockPoint, block);
          try {
            await Future.wait([first.expectReached(), second.expectReached()]);
            await first.expectHeld();
            await second.expectHeld();

            second.release();
            await second.expectCommitted();
            await first.expectStillHeld();

            first.release();
            await first.expectCommitted();
          } finally {
            second.release();
            await second.finish();
          }
        } finally {
          first.release();
          await first.finish();
        }
      },
    );

    test(
      'every write completes with the same result with an unarmed barrier and a no-op',
      () async {
        Future<Map<LockStepPath, _Rows>> exercisePaths() async {
          final observed = <LockStepPath, _Rows>{};
          for (final path in LockStepPath.values) {
            await fixture.reset();
            final scenario = await fixture.prepare(path);
            expect(await scenario.read(), scenario.before, reason: path.name);
            await scenario.run().timeout(ownerGraphWriteLimit);
            final rows = await scenario.read();
            expect(rows, scenario.after, reason: path.name);
            observed[path] = rows;
          }
          return observed;
        }

        await configureBarrierGraph();
        final unarmed = await exercisePaths();
        await resetLockStepGraph();
        await configureSessionDatabaseTestGraph(target.databaseEnv);
        requireLockStepHook<NoopLockStepHook>(
          resolveLockStepHook(),
          graph: 'The dev DI graph',
        );
        final noop = await exercisePaths();
        expect(unarmed, noop);
      },
    );
    group('Concurrent writes against a personal handover', () {
      Future<BarrierLockStepHook> configure() {
        getIt.registerSingleton<PhantomMergeWakePort>(
          const PhantomMergeWakePort.disabled(),
        );
        return configureBarrierGraph();
      }

      for (final acceptFirst in [true, false]) {
        test(
          acceptFirst
              ? 'a claimed personal link cannot be revoked and both shares deliver once'
              : 'revocation wins over a waiting claim without creating a connection or delivering shares',
          () async {
            final hook = await configure();
            final pair = await fixture._seedPair();
            final invite = await fixture._invite(pair);
            final request = await fixture.seedRequest(pair.owner);
            final phantoms = getIt<PhantomCase>();
            expect(
              await phantoms.forwardRequest(
                ownerId: pair.owner,
                phantomId: invite.person,
                beaconId: request,
                note: 'For our neighbour',
              ),
              invite.code,
            );
            final post = await seedPendingPost(
              fixture.observer,
              owner: pair.owner,
              phantoms: [invite.person],
            );
            final inbox = getIt<InvitationCase>();
            Future<({InviteAcceptance? result, int? errorCode})> claim() async {
              try {
                final result = await inbox.acceptAsExisting(
                  code: invite.code,
                  userId: pair.joiner,
                );
                return (result: result, errorCode: null);
              } on ExceptionBase catch (error) {
                // Preserve caller-visible domain errors as outcomes so the
                // refusal assertion cannot skip verification of side effects.
                return (result: null, errorCode: error.code.codeNumber);
              }
            }

            Future<bool> revoke() =>
                inbox.delete(invitationId: invite.code, userId: pair.owner);
            late final ({InviteAcceptance? result, int? errorCode}) acceptance;
            if (acceptFirst) {
              final (claimed, revoked) = await fixture.interleave(
                hook,
                LockStepHook.acceptAfterClaim,
                claim,
                revoke,
              );
              acceptance = claimed;
              expect(revoked, isFalse);
              expect(acceptance, (
                result: InviteAcceptance.accepted,
                errorCode: null,
              ));
              await fixture._runMerge().timeout(ownerGraphWriteLimit);
            } else {
              // There is no revoke checkpoint. Hold the real revoke write open
              // so acceptance reads the pre-commit invitation on a second session.
              final deleted = Completer<void>();
              final commit = Completer<void>();
              final revoking =
                  getIt<OwnerGraphTransactionPort>()
                      .run(
                        {pair.owner},
                        pair.owner,
                        (_) async {
                          final result = await revoke();
                          deleted.complete();
                          await commit.future;
                          return result;
                        },
                      )
                      .timeout(ownerGraphWriteLimit)
                    ..ignore();
              Future<({InviteAcceptance? result, int? errorCode})>? claiming;
              try {
                await Future.any([
                  deleted.future,
                  revoking.then((_) => fail('Revocation escaped the barrier')),
                ]).timeout(ownerGraphWriteLimit);
                claiming = claim().timeout(ownerGraphWriteLimit)..ignore();
                await fixture.waitForCompetingWrite(claiming);
              } finally {
                commit.complete();
                await Future.wait([
                  revoking,
                  ?claiming,
                ]).timeout(ownerGraphWriteLimit);
              }
              expect(await revoking, isTrue);
              acceptance = await claiming;
              final pairIds = {'owner': pair.owner, 'joiner': pair.joiner};
              expect(
                await fixture._rows(
                  '''
SELECT id FROM public.phantom_merge_job
WHERE invitation_id = @code OR phantom_id = @person OR user_id = @joiner
''',
                  {
                    'code': invite.code,
                    'person': invite.person,
                    'joiner': pair.joiner,
                  },
                ),
                isEmpty,
              );
              expect(
                await fixture._rows('''
SELECT subject, object FROM public.vote_user
WHERE (subject, object) IN ((@owner, @joiner), (@joiner, @owner)) AND amount > 0
''', pairIds),
                isEmpty,
              );
              expect(
                await fixture._rows('''
SELECT viewer_id, subject_id FROM public.user_contact
WHERE (viewer_id, subject_id) IN ((@owner, @joiner), (@joiner, @owner))
''', pairIds),
                isEmpty,
              );
            }
            final rows = await pendingForwardSnapshot(
              fixture.observer,
              pair.owner,
            );
            expect(
              rows.map((row) => row['beacon_id']),
              unorderedEquals([request, post]),
            );
            for (final row in rows) {
              final beacon = row['beacon_id']! as String;
              final edges = await fixture.deliveryEdges(beacon, pair.joiner);
              expect(row['state'], acceptFirst ? 'delivered' : 'lapsed');
              expect(await fixture.canRead(beacon, pair.joiner), acceptFirst);
              if (acceptFirst) {
                expect(row['forward_edge_id'], isA<String>());
                expect(edges, [
                  [row['forward_edge_id'], null],
                ]);
              } else {
                expect(row['forward_edge_id'], isNull);
                expect(edges, isEmpty);
              }
            }
            if (!acceptFirst) {
              expect(
                acceptance,
                anyOf(
                  (result: null, errorCode: 1002),
                  (result: InviteAcceptance.notClaimed, errorCode: null),
                ),
                reason:
                    'A revoked link must be reported as missing or not claimed.',
              );
            }
          },
        );
      }

      for (final authorBlocks in [true, false]) {
        for (final deliverFirst in [true, false]) {
          final blocker = authorBlocks ? 'author' : 'recipient';
          test(
            deliverFirst
                ? 'a block by the $blocker cancels the just-delivered Post edge'
                : 'a block by the $blocker lapses a claimed Post before it can create an edge',
            () async {
              final hook = await configure();
              final pair = await fixture._seedPair();
              final invite = await fixture._invite(pair);
              final post = await seedPendingPost(
                fixture.observer,
                owner: pair.owner,
                phantoms: [invite.person],
              );
              final recovery = PostDeliveryFixture()..writer = fixture.observer;
              // Stop at the real post-commit delivery boundary, then race
              // recovery of the claim against the direct block.
              await recovery
                  .interrupt(
                    (post: post, contact: invite.person, invite: invite.code),
                    recipient: pair.joiner,
                  )
                  .timeout(ownerGraphWriteLimit);
              final initial = (await pendingForwardSnapshot(
                fixture.observer,
                pair.owner,
              )).single;
              expect(initial['state'], 'claimed');
              expect(initial['recipient_id'], pair.joiner);
              expect(await fixture.deliveryEdges(post, pair.joiner), isEmpty);
              final delivery = getIt<PhantomForwardDeliveryCase>();
              Future<void> block() => getIt<UserBlockCase>().block(
                confirmTrustLoss: true,
                blockerId: authorBlocks ? pair.owner : pair.joiner,
                blockedId: authorBlocks ? pair.joiner : pair.owner,
                cascadeMode: 0,
              );
              if (deliverFirst) {
                await fixture.interleave(
                  hook,
                  LockStepHook.deliveryAfterPostLock,
                  delivery.sweep,
                  block,
                );
              } else {
                await fixture.interleave(
                  hook,
                  LockStepHook.blockAfterBlockWrite,
                  block,
                  delivery.sweep,
                );
              }
              final after = await pendingForwardSnapshot(
                fixture.observer,
                pair.owner,
              );
              final row = after.single;
              final edges = await fixture.deliveryEdges(post, pair.joiner);
              expect(row['id'], initial['id']);
              expect(await fixture.canRead(post, pair.joiner), isFalse);
              if (deliverFirst) {
                expect(row['state'], 'delivered');
                expect(row['forward_edge_id'], isA<String>());
                expect(edges, [
                  [row['forward_edge_id'], isNotNull],
                ]);
              } else {
                expect(row['state'], 'lapsed');
                expect(
                  row['lapse_reason'],
                  PhantomForwardLapsed.forwardNoLongerAllowed.reason,
                );
                expect(row['forward_edge_id'], isNull);
                expect(edges, isEmpty);
              }
              await delivery.sweep().timeout(ownerGraphWriteLimit);
              expect(
                await pendingForwardSnapshot(fixture.observer, pair.owner),
                after,
              );
              expect(await fixture.deliveryEdges(post, pair.joiner), edges);
              expect(await fixture.canRead(post, pair.joiner), isFalse);
            },
          );
        }
      }
    });
  }, skip: skip);
}

Future<void> _checkPause(
  _Fixture fixture,
  BarrierLockStepHook barrier,
  String point,
  _Scenario scenario, {
  int openTransactionsWhilePaused = 1,
  Future<void> Function()? probeLock,
  bool lockIsHeldWhilePaused = true,
}) async {
  expect(await scenario.read(), scenario.before, reason: 'before $point');
  expect(await fixture.openTransactions(), isEmpty);
  await probeLock?.call();
  final pending = _Pending(barrier, point, scenario);
  try {
    await pending.expectReached();
    expect(
      await fixture.openTransactions(),
      hasLength(openTransactionsWhilePaused),
      reason: 'Unexpected PostgreSQL transaction state at $point.',
    );
    if (probeLock != null) {
      if (lockIsHeldWhilePaused) {
        await expectLater(probeLock(), _lockUnavailable);
      } else {
        await probeLock();
      }
    }
    await pending.expectHeld();
  } finally {
    pending.release();
    await pending.finish();
  }
  await pending.expectCommitted();
  await probeLock?.call();
}

final class _Pending {
  _Pending(this.barrier, this.point, this.scenario) {
    barrier.arm(point);
    _completion = Future<void>.sync(scenario.run).whenComplete(() {
      _finished = true;
    })..ignore();
  }

  final BarrierLockStepHook barrier;
  final String point;
  final _Scenario scenario;
  late final Future<void> _completion;
  bool _finished = false;
  bool _released = false;

  bool get completed => _finished;

  Future<void> expectReached() async {
    final reached = await Future.any([
      barrier.waitUntilReached(point).then((_) => true),
      _completion.then((_) => false),
    ]).timeout(ownerGraphWriteLimit);
    if (!reached) {
      // Check the outcome so an invalid fixture cannot masquerade as an
      // operation escaping the barrier.
      await expectCommitted();
      fail('The real write committed without stopping at $point.');
    }
  }

  Future<void> expectHeld() async {
    expect(
      await scenario.read(),
      scenario.before,
      reason: 'while held at $point',
    );
    expect(_finished, isFalse, reason: 'The call must stay pending at $point.');
  }

  Future<void> expectStillHeld() async {
    final stayedPending = await Future.any([
      _completion.then((_) => false),
      Future.delayed(const Duration(milliseconds: 100), () => true),
    ]).timeout(ownerGraphWriteLimit);
    expect(stayedPending, isTrue, reason: '$point has not been released.');
    await expectHeld();
  }

  void release() {
    if (_released) return;
    _released = true;
    barrier.release(point);
  }

  Future<void> finish() => _completion.timeout(ownerGraphWriteLimit);

  Future<void> expectCommitted() async {
    await finish();
    expect(
      await scenario.read(),
      scenario.after,
      reason: 'after releasing $point',
    );
  }
}

typedef _Rows = List<List<Object?>>;

final class _Scenario {
  const _Scenario({
    required this.run,
    required this.read,
    required this.after,
    this.before = const [],
    this.probeLock,
  });

  final Future<void> Function() run;
  final Future<_Rows> Function() read;
  final _Rows before;
  final _Rows after;
  final Future<void> Function()? probeLock;
}

typedef _Pair = ({String owner, String joiner});
typedef _Invite = ({String person, String code});

final class _Fixture {
  _Fixture(this.observer);

  // The graph uses the app pool. This separate session sees committed rows.
  final Connection observer;
  int _pairNumber = 0;

  Future<Result> _sql(String sql, [Map<String, Object?> args = const {}]) =>
      observer.execute(
        Sql.named(sql),
        parameters: args,
        timeout: ownerGraphWriteLimit,
      );

  Future<_Rows> _rows(String sql, Map<String, Object?> args) async =>
      (await _sql(sql, args)).map((row) => row.toList()).toList();

  Future<Result> openTransactions() => _sql('''
SELECT pid FROM pg_stat_activity
WHERE datname = current_database()
  AND backend_type = 'client backend'
  AND pid <> pg_backend_pid()
  AND xact_start IS NOT NULL
''');

  Future<void> _probeRowLock(String sql, String code) => observer
      .runTx((tx) async {
        final locked = await tx.execute(
          Sql.named(sql),
          parameters: {'code': code},
          timeout: const Duration(seconds: 1),
        );
        expect(locked.single.single, code);
      })
      .timeout(ownerGraphWriteLimit);

  Future<void> reset() async {
    await _sql('TRUNCATE public."user", public.attention_occurrence CASCADE');
    _pairNumber = 0;
  }

  Future<_Pair> _seedPair() async {
    final suffix = (++_pairNumber).toString().padLeft(9, '0');
    final pair = (owner: 'Ula$suffix', joiner: 'Ulb$suffix');
    for (final (offset, id) in [pair.owner, pair.joiner].indexed) {
      await _sql(
        'INSERT INTO public."user" (id, display_name, public_key) '
        'VALUES (@id, @id, @key)',
        {
          'id': id,
          'key': pgTestPublicKey('lock-step', _pairNumber * 2 - 1 + offset),
        },
      );
    }
    return pair;
  }

  Future<(T, U)> interleave<T, U>(
    BarrierLockStepHook hook,
    String point,
    Future<T> Function() first,
    Future<U> Function() second,
  ) async {
    hook.arm(point);
    final left = Future<T>.sync(first).timeout(ownerGraphWriteLimit)..ignore();
    Future<U>? right;
    try {
      await Future.any([
        hook.waitUntilReached(point),
        left.then((_) => fail('First write did not pause at $point')),
      ]).timeout(ownerGraphWriteLimit);
      right = Future<U>.sync(second).timeout(ownerGraphWriteLimit)..ignore();
      await waitForCompetingWrite(right);
    } finally {
      hook.release(point);
      await Future.wait<Object?>([
        left,
        ?right,
      ]).timeout(ownerGraphWriteLimit);
    }
    return (await left, await right);
  }

  Future<void> waitForCompetingWrite<T>(Future<T> contender) async {
    var done = false;
    final completion = contender.whenComplete(() => done = true)..ignore();
    final clock = Stopwatch()..start();
    while (clock.elapsed < ownerGraphWriteLimit) {
      final blocked = await _sql('''
SELECT EXISTS (
  SELECT 1 FROM pg_stat_activity WHERE datname = current_database()
  AND wait_event_type = 'Lock' AND cardinality(pg_blocking_pids(pid)) > 0
)
''');
      if (blocked.single.single! as bool) return;
      if (done) {
        await completion;
        return; // A valid early refusal is checked by the caller.
      }
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
    fail('The competing write did not reach a PostgreSQL lock wait.');
  }

  Future<String> seedRequest(String owner) async =>
      (await _sql(
            '''
INSERT INTO public.beacon
  (user_id, title, description, status, forward_policy, is_discoverable, published_at)
VALUES (@owner, 'Help with the garden', '', 0, 1, false, now()) RETURNING id
''',
            {'owner': owner},
          )).single.single!
          as String;

  Future<_Rows> deliveryEdges(String beacon, String recipient) => _rows(
    '''
SELECT id, cancelled_at FROM public.beacon_forward_edge
WHERE beacon_id = @beacon AND recipient_id = @recipient ORDER BY id
''',
    {'beacon': beacon, 'recipient': recipient},
  );

  Future<bool> canRead(String beacon, String recipient) async =>
      (await _sql(
            'SELECT public.beacon_can_read_content(@beacon, @recipient)',
            {'beacon': beacon, 'recipient': recipient},
          )).single.single!
          as bool;

  Future<_Scenario> prepare(
    LockStepPath path, {
    BarrierLockStepHook? barrier,
    String? checkpoint,
  }) async {
    final pair = await _seedPair();
    return switch (path) {
      LockStepPath.accept => _accept(pair),
      LockStepPath.merge => _merge(pair),
      LockStepPath.manualLink => _link(pair, undo: false),
      LockStepPath.unmerge => _link(
        pair,
        undo: true,
        invite: checkpoint == LockStepHook.unmergeAfterVoteDelete,
      ),
      LockStepPath.block => _block(pair),
      LockStepPath.delivery => _delivery(pair),
      LockStepPath.tag
          when checkpoint == LockStepHook.tagRestoreBeforeMemberFk =>
        _tagRestore(pair),
      LockStepPath.tag => _tag(pair),
      LockStepPath.anchor => _anchor(pair, checkpoint: checkpoint),
      LockStepPath.import => _import(pair),
      LockStepPath.erasure => _erasure(pair),
      LockStepPath.tie => _tie(pair),
      LockStepPath.signup => _signup(pair),
      LockStepPath.votes => _vote(pair),
      LockStepPath.ledger => _ledger(
        pair,
        barrier,
        checkpoint ?? LockStepHook.ledgerAfterPair,
      ),
    };
  }

  Future<_Scenario> _signup(_Pair pair) async {
    final invite = await getIt<InvitationCase>().create(
      userId: pair.owner,
      addresseeName: 'New neighbour',
    );
    return _Scenario(
      run: () async {
        await getIt<CredentialAuthCase>().resolveOrCreate(
          type: CredentialType.emailOtp,
          identifier: '${pair.owner}@lock-step.invalid',
          displayName: 'New neighbour',
          inviteId: invite.id,
        );
      },
      read: () => _rows(
        '''
SELECT outbound.amount, inbound.amount
FROM public.invitation i
JOIN public.vote_user outbound ON outbound.subject = i.user_id
  AND outbound.object = i.invited_id
JOIN public.vote_user inbound ON inbound.subject = i.invited_id
  AND inbound.object = i.user_id
WHERE i.id = @code
''',
        {'code': invite.id},
      ),
      after: const [
        [1, 1],
      ],
    );
  }

  _Scenario _vote(_Pair pair) => _Scenario(
    run: () => getIt<UserTrustEdgeCase>().setUserVote(
      subjectUserId: pair.owner,
      objectUserId: pair.joiner,
      amount: 1,
    ),
    read: () => _rows(
      'SELECT amount FROM public.vote_user '
      'WHERE subject = @owner AND object = @joiner',
      {'owner': pair.owner, 'joiner': pair.joiner},
    ),
    after: const [
      [1],
    ],
  );

  _Scenario _ledger(_Pair pair, BarrierLockStepHook? barrier, String point) {
    const source = 'lock-step-ledger';
    Future<void> record() => getIt<MutatingUnitOfWorkPort>().run(
      actorUserId: pair.owner,
      action: () async {
        if (barrier != null) {
          await getIt<TenturaDb>().customStatement(
            "SET LOCAL $ledgerPairCheckpointSetting = '$point'",
          );
        }
        await getIt<TrustLedgerPort>().record([
          LedgerEvidence(
            subjectId: pair.owner,
            objectId: pair.joiner,
            kind: TrustEvidenceKind.vouch,
            count: 1,
            sourceKey: source,
          ),
        ]);
      },
    );
    return _Scenario(
      run: barrier == null
          ? record
          : () => _pauseLedgerProjection(record, barrier, point),
      read: () => _rows(
        'SELECT count FROM public.trust_evidence WHERE source_key = @source '
        'AND subject_user_id = @owner AND object_user_id = @joiner',
        {'owner': pair.owner, 'joiner': pair.joiner, 'source': source},
      ),
      after: const [
        [1.0],
      ],
    );
  }

  Future<void> _pauseLedgerProjection(
    Future<void> Function() record,
    BarrierLockStepHook barrier,
    String point,
  ) async {
    final gate = await armLedgerPairCheckpoint(observer);
    var completed = false;
    final operation = record().whenComplete(() => completed = true)..ignore();
    final clock = Stopwatch()..start();
    try {
      while (!completed && clock.elapsed < ownerGraphWriteLimit) {
        final waiting = await _sql(
          '''
SELECT EXISTS (
  SELECT 1 FROM pg_stat_activity
  WHERE datname = current_database() AND @gate = ANY(pg_blocking_pids(pid))
)
''',
          {'gate': gate},
        );
        if (waiting.single.single == true) {
          await barrier.pause(point);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }
      if (completed) await operation;
      fail('The projection did not wait at $point.');
    } finally {
      await releaseSqlCheckpoint(observer);
      await operation.timeout(ownerGraphWriteLimit);
    }
  }

  Future<void> _probeOwnerScope(String owner) {
    return observer
        .runTx((tx) async {
          // Advisory locks have no NOWAIT clause. A short nonzero server
          // timeout gives the same real SQLSTATE when the lock is held.
          await tx.execute("SET LOCAL lock_timeout = '100ms'");
          await tx.execute(
            Sql.named(
              'SELECT pg_advisory_xact_lock(hashtextextended(@key, 4242))',
            ),
            parameters: {'key': 'owner_graph:$owner'},
            timeout: const Duration(seconds: 1),
          );
        })
        .timeout(ownerGraphWriteLimit);
  }

  Future<String> _person(_Pair pair) => getIt<PhantomCase>().create(
    ownerId: pair.owner,
    name: 'Private neighbour',
  );

  Future<_Invite> _invite(_Pair pair) async {
    final person = await _person(pair);
    final code = await getIt<PhantomCase>().saveInvite(
      ownerId: pair.owner,
      id: person,
      rotate: false,
    );
    return (person: person, code: code);
  }

  Future<void> _acceptInvite(_Pair pair, String code) async {
    expect(
      await getIt<InvitationCase>().acceptAsExisting(
        code: code,
        userId: pair.joiner,
      ),
      InviteAcceptance.accepted,
    );
  }

  Future<void> _runMerge() => getIt<PhantomMergeCase>().runDue(
    leaseOwner: 'lock-step-test-worker',
    clock: DateTime.timestamp,
  );

  Future<_Scenario> _accept(_Pair pair) async {
    final invite = await _invite(pair);
    return _Scenario(
      run: () => _acceptInvite(pair, invite.code),
      read: () => _rows(
        '''
SELECT i.invited_id, j.state, (
  SELECT count(*) FROM public.vote_user
  WHERE (subject, object) IN ((i.user_id, @joiner), (@joiner, i.user_id))
    AND amount = 1
)
FROM public.invitation i
LEFT JOIN public.phantom_merge_job j ON j.invitation_id = i.id
WHERE i.id = @code
''',
        {'code': invite.code, 'joiner': pair.joiner},
      ),
      before: const [
        [null, null, 0],
      ],
      after: [
        [pair.joiner, 'queued', 2],
      ],
      probeLock: () => _probeRowLock(
        'SELECT id FROM public.invitation WHERE id = @code FOR UPDATE NOWAIT',
        invite.code,
      ),
    );
  }

  Future<_Scenario> _merge(_Pair pair) async {
    final invite = await _invite(pair);
    await _acceptInvite(pair, invite.code);
    return _Scenario(
      run: _runMerge,
      read: () => _rows(
        '''
SELECT j.state, m.user_id
FROM public.phantom_merge_job j
LEFT JOIN public.phantom_merge m ON m.phantom_id = j.phantom_id
WHERE j.invitation_id = @code
''',
        {'code': invite.code},
      ),
      before: const [
        ['queued', null],
      ],
      after: [
        ['done', pair.joiner],
      ],
      probeLock: () => _probeOwnerScope(pair.owner),
    );
  }

  Future<void> _confirmLink(_Pair pair) async {
    final merges = getIt<PhantomMergeCase>();
    final proposal = (await merges.pendingLinkProposalIds(pair.joiner)).single;
    expect(
      await merges.answerLinkProposal(
        id: proposal,
        userId: pair.joiner,
        confirm: true,
      ),
      isTrue,
    );
  }

  Future<_Scenario> _link(
    _Pair pair, {
    required bool undo,
    bool invite = false,
  }) async {
    final invitation = invite ? await _invite(pair) : null;
    final person = invitation?.person ?? await _person(pair);
    final merges = getIt<PhantomMergeCase>();
    if (invitation != null) {
      await seedOtherConnection(observer, pair.owner);
      await _acceptInvite(pair, invitation.code);
      await _runMerge();
    } else {
      await _seedLinkCandidate(pair);
      expect(
        await merges.link(
          ownerId: pair.owner,
          phantomId: person,
          userId: pair.joiner,
        ),
        isTrue,
      );
      // A manual link merges when the account answers «That's me».
      if (undo) await _confirmLink(pair);
    }
    return _Scenario(
      run: undo
          ? () async {
              expect(
                await merges.unmerge(
                  confirmTrustLoss: true,
                  ownerId: pair.owner,
                  phantomId: person,
                ),
                isTrue,
              );
            }
          : () => _confirmLink(pair),
      read: () => _rows(
        '''
SELECT user_id, undone_at IS NOT NULL
FROM public.phantom_merge WHERE phantom_id = @person
''',
        {'person': person},
      ),
      before: undo
          ? [
              [pair.joiner, false],
            ]
          : const [],
      after: [
        [pair.joiner, undo],
      ],
    );
  }

  Future<_Scenario> _block(_Pair pair) async {
    await getIt<ContactCase>().set(
      viewerId: pair.owner,
      subjectId: pair.joiner,
      contactName: 'Saved neighbour',
    );
    return _Scenario(
      run: () => getIt<UserBlockCase>().block(
        blockerId: pair.owner,
        blockedId: pair.joiner,
        cascadeMode: 0,
      ),
      read: () => _rows(
        '''
SELECT EXISTS (
  SELECT 1 FROM public.user_block WHERE blocker_id = @owner AND blocked_id = @joiner
), (
  SELECT contact_name FROM public.user_contact WHERE viewer_id = @owner AND subject_id = @joiner
)
''',
        {'owner': pair.owner, 'joiner': pair.joiner},
      ),
      before: const [
        [false, 'Saved neighbour'],
      ],
      after: const [
        [true, null],
      ],
    );
  }

  Future<_Scenario> _delivery(_Pair pair) async {
    final person = await _person(pair);
    final beacon =
        (await _sql(
              '''
INSERT INTO public.beacon
  (user_id, title, description, status, kind, is_discoverable, published_at)
VALUES (@owner, 'Help with the garden', '', @status, @kind, false, now())
RETURNING id
''',
              {
                'owner': pair.owner,
                'status': BeaconStatus.open.smallintValue,
                'kind': BeaconKind.request.value,
              },
            )).single.single!
            as String;
    await getIt<PhantomCase>().forwardRequest(
      ownerId: pair.owner,
      phantomId: person,
      beaconId: beacon,
      note: 'For our neighbour',
    );
    await _seedLinkCandidate(pair);
    // Direct delivery needs mutual visibility, even though linking does not.
    await _seedLinkCandidate((owner: pair.joiner, joiner: pair.owner));
    expect(
      await getIt<PhantomMergeCase>().link(
        ownerId: pair.owner,
        phantomId: person,
        userId: pair.joiner,
      ),
      isTrue,
    );
    await _confirmLink(pair);
    final offer =
        (await _sql(
              '''
SELECT id FROM public.phantom_pending_forward
WHERE beacon_id = @beacon AND sender_id = @owner AND state = 'offered'
''',
              {'beacon': beacon, 'owner': pair.owner},
            )).single.single!
            as String;
    return _Scenario(
      run: () async {
        expect(
          await getIt<PhantomForwardDeliveryCase>().confirm(
            senderId: pair.owner,
            id: offer,
          ),
          isTrue,
        );
      },
      read: () => _rows(
        '''
SELECT sender_id, recipient_id FROM public.beacon_forward_edge
WHERE beacon_id = @beacon AND recipient_id = @joiner AND cancelled_at IS NULL
''',
        {'beacon': beacon, 'joiner': pair.joiner},
      ),
      after: [
        [pair.owner, pair.joiner],
      ],
    );
  }

  Future<void> _seedLinkCandidate(_Pair pair) => _sql(
    'INSERT INTO public.vote_user (subject, object, amount) VALUES (@owner, @joiner, 1)',
    {'owner': pair.owner, 'joiner': pair.joiner},
  );

  Future<_Scenario> _tag(_Pair pair) async {
    final person = await _person(pair);
    final tags = getIt<PeopleTagsCase>();
    final tag = await tags.create(
      ownerId: pair.owner,
      name: 'Neighbours',
      clientOpId: 'new-tag',
    );
    return _Scenario(
      run: () => tags.applyMembers(
        ownerId: pair.owner,
        clientOpId: 'tag-entry',
        ops: [
          {
            'tagId': tag.id,
            'personId': person,
            'op': 'add',
            'source': kPersonTagSourceManual,
          },
        ],
      ),
      read: () => _rows(
        '''
SELECT owner_id FROM public.phantom_tag_member WHERE tag_id = @tag AND phantom_id = @person
''',
        {'tag': tag.id, 'person': person},
      ),
      after: [
        [pair.owner],
      ],
    );
  }

  Future<_Scenario> _tagRestore(_Pair pair) async {
    final tags = getIt<PeopleTagsCase>();
    final tag = await tags.create(
      ownerId: pair.owner,
      name: 'Neighbours',
      clientOpId: 'new-tag',
    );
    await tags.applyMembers(
      ownerId: pair.owner,
      clientOpId: 'tag-entry',
      ops: [
        {
          'tagId': tag.id,
          'personId': pair.joiner,
          'op': 'add',
          'source': kPersonTagSourceManual,
        },
      ],
    );
    final snapshot = await tags.delete(
      ownerId: pair.owner,
      id: tag.id,
      clientOpId: 'delete-tag',
    );
    return _Scenario(
      run: () => tags.restore(
        ownerId: pair.owner,
        snapshot: snapshot,
        clientOpId: 'restore-tag',
      ),
      read: () => _rows(
        'SELECT person_id FROM public.person_tag_member WHERE tag_id = @tag',
        {'tag': tag.id},
      ),
      after: [
        [pair.joiner],
      ],
    );
  }

  Future<_Scenario> _anchor(_Pair pair, {required String? checkpoint}) async {
    final person = await _person(pair);
    final waitForScope = checkpoint == LockStepHook.anchorAfterScopeWait;
    Future<void> apply() async {
      final result = await getIt<ConstellationAnchorCase>().apply(
        viewerId: pair.owner,
        ops: [
          AnchorApplyOp(
            clientOpId: 'place-pin',
            kind: AnchorOpKind.upsert,
            target: ConstellationAnchorPhantomTarget(person),
            position: const ConstellationAnchorPosition(
              xUnits: 9.5,
              yUnits: 18.75,
              coordinateSpaceVersion: 1,
            ),
          ),
        ],
      );
      expect(result.results.map((op) => op.status), [AnchorOpStatus.ok]);
    }

    Future<void> applyAfterScopeWait() async {
      // The observer can hold the scope even when the app has only one lease.
      final scope = ['owner_graph:${pair.owner}'];
      await observer.execute(
        lockAdvisorySessionScopeSql,
        parameters: scope,
        timeout: ownerGraphWriteLimit,
      );
      final write = apply()..ignore();
      try {
        expect(
          await waitsForOwnerGraphScope(observer, pair.owner, write),
          isTrue,
        );
      } finally {
        final unlocked = await observer.execute(
          unlockAdvisorySessionScopeSql,
          parameters: scope,
          timeout: ownerGraphWriteLimit,
        );
        expect(unlocked.single.single, isTrue);
        await write;
      }
    }

    return _Scenario(
      run: waitForScope ? applyAfterScopeWait : apply,
      read: () => _rows(
        '''
SELECT x_units, y_units FROM public.constellation_anchor
WHERE viewer_id = @owner AND target_kind = 'PHANTOM' AND target_id = @person
''',
        {'owner': pair.owner, 'person': person},
      ),
      after: const [
        [9.5, 18.75],
      ],
      probeLock:
          waitForScope || checkpoint == LockStepHook.anchorBeforeScopeAttempt
          ? () => _probeOwnerScope(pair.owner)
          : null,
    );
  }

  _Scenario _import(_Pair pair) => _Scenario(
    run: () async {
      final result = await getIt<PhantomCase>().createBatch(
        ownerId: pair.owner,
        contacts: const [(name: 'Imported neighbour', emails: [], phones: [])],
        keepContacts: false,
        clientOpId: 'import-neighbour',
      );
      expect(result.refused, isEmpty);
      expect(result.created, hasLength(1));
    },
    read: () => _rows(
      'SELECT display_name FROM public.phantom WHERE owner_id = @owner',
      {'owner': pair.owner},
    ),
    after: const [
      ['Imported neighbour'],
    ],
  );

  _Scenario _erasure(_Pair pair) => _Scenario(
    run: () async {
      expect(
        await getIt<AccountErasureCase>().deleteById(id: pair.joiner),
        isTrue,
      );
    },
    read: () => _rows('SELECT id FROM public."user" WHERE id = @id', {
      'id': pair.joiner,
    }),
    before: [
      [pair.joiner],
    ],
    after: const [],
  );

  Future<_Scenario> _tie(_Pair pair) async {
    final person = await _person(pair);
    const kind = PhantomTieKind.knowEachOther;
    return _Scenario(
      run: () async {
        expect(
          await getIt<PhantomTieCase>().create(
            author: pair.owner,
            from: PersonSubject.user(pair.owner),
            to: PersonSubject.phantom(person),
            kind: kind,
          ),
          isNotEmpty,
        );
      },
      read: () => _rows(
        '''
SELECT from_user_id, kind FROM public.phantom_tie WHERE author_id = @owner AND to_phantom_id = @person
''',
        {'owner': pair.owner, 'person': person},
      ),
      after: [
        [pair.owner, kind.value],
      ],
    );
  }
}
