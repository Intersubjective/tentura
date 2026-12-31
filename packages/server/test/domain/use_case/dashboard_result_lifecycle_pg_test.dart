@Tags(['pg'])
library;

import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/consts/beacon_hierarchy_consts.dart';
import 'package:tentura_server/consts/beacon_participant_status_bits.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/data/repository/beacon_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/data/repository/commitment_repository.dart';
import 'package:tentura_server/data/repository/help_offer_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/domain/closure/closure_entities.dart';
import 'package:tentura_server/domain/closure/closure_outcome.dart';
import 'package:tentura_server/domain/closure/finalize_reason.dart';
import 'package:tentura_server/domain/commitment/commitment_event_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';

import '../../support/beacon_not_request_matcher.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/post_publish_pg_support.dart';
import '../../support/request_success_confirmation.dart';
import '../../support/request_success_pg_stack.dart';
import '../../support/user_erasure_test_stack.dart';

const _author = 'Uresultaut01';
const _id = 'Bresultreq01';
const _helpers = ['Uresulthlp01', 'Uresulthlp02', 'Uresulthlp03'];
const _story = 'The garden is ready.';
const _lifecycle = BeaconActivityEventTypeBits.beaconLifecycleChanged;

Matcher _rejects(ClosureExceptionCode code) => throwsA(
  isA<ClosureException>().having((e) => e.closureCode, 'closureCode', code),
);

/// Abort the real transaction after its last write, even on a direct close
/// with no receipt recipients. Observe the tentative status on that transaction
/// before checking rollback through the independent writer connection.
final class _FailBeforeCommit extends MutatingUnitOfWork {
  _FailBeforeCommit(super._database) : _beacons = BeaconRepository(_database);

  final BeaconRepository _beacons;
  final error = StateError('rollback before closure commit');
  final attempted = <BeaconStatus>[];

  @override
  Future<T> run<T>({
    required Future<T> Function() action,
    String? actorUserId,
  }) => super.run<T>(
    actorUserId: actorUserId,
    action: () async {
      await action();
      attempted.add((await _beacons.getBeaconById(beaconId: _id)).status);
      throw error;
    },
  );
}

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_RESULT_LIFECYCLE_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_result_lifecycle',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }
  late DisposablePgWriterSession session;
  late TenturaDb db;
  late RequestSuccessPgStack stack;
  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    db = openDisposablePgDatabase(target);
  });
  tearDownAll(() => tearDownDisposablePgWriter(session: session, drift: db));

  Future<List<List<Object?>>> rows(String sql) async =>
      (await session.writer.execute(sql)).map((r) => r.toList()).toList();

  Future<void> seed({bool post = false}) async {
    stack = RequestSuccessPgStack(db);
    final writer = session.writer;
    await writer.execute('''
TRUNCATE public.beacon, public.attention_occurrence, public.trust_evidence,
         public.trust_publish_queue CASCADE
''');
    for (final (i, user) in [_author, ..._helpers].indexed) {
      await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$user', '$user', '${pgTestPublicKey('result', i + 1)}')
ON CONFLICT (id) DO NOTHING
''');
    }
    await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, kind, published_at, is_discoverable)
VALUES ('$_id', '$_author', '${post ? '' : 'Garden work'}', '', 0, ${post ? 1 : 0}, now(), ${!post})
''');
  }

  setUp(seed);

  Future<void> admit(int count) async {
    if (count == 0) return;
    final offers = HelpOfferRepository(db);
    final room = BeaconRoomRepository(db);
    final commitments = CommitmentRepository(db);
    for (final helper in _helpers.take(count)) {
      await offers.upsert(beaconId: _id, userId: helper);
      await room.inviteOfferUserToBeaconRoom(
        beaconId: _id,
        offerUserId: helper,
        authorUserId: _author,
        participantStatus: BeaconParticipantStatusBits.admitted,
      );
      for (final kind in [
        CommitmentEventKind.offered,
        CommitmentEventKind.acknowledged,
      ]) {
        await commitments.record(
          beaconId: _id,
          userId: helper,
          actorUserId: helper,
          kind: kind,
        );
      }
    }
    await stack.beacons.recordBeaconStatusTransition(
      beaconId: _id,
      fromStatus: BeaconStatus.open,
      toStatus: BeaconStatus.enoughHelp,
      reason: BeaconLifecycleChangeReason.enoughHelp,
      actorId: _author,
    );
  }

  Future<void> close({required bool? confirmed, String actor = _author}) =>
      closeRequest(
        stack.closure,
        authorId: actor,
        beaconId: _id,
        successConfirmed: confirmed,
      );

  Future<void> closeNow({int epoch = 1}) => stack.closure.closeNow(
    authorId: _author,
    beaconId: _id,
    expectedEpoch: epoch,
  );

  Future<void> expire() async {
    await session.writer.execute('''
UPDATE public.beacon_closure SET opened_at = now() - interval '8 days',
  closes_at = now() - interval '1 day' WHERE beacon_id = '$_id' AND status = 0
''');
  }

  Future<void> expectStatus(BeaconStatus status) async {
    expect(
      (await rows(
        "SELECT status FROM public.beacon WHERE id = '$_id'",
      )).single.single,
      status.smallintValue,
    );
  }

  Future<void> expectState(
    BeaconStatus status, {
    bool pending = false,
    bool published = false,
  }) async {
    await expectStatus(status);
    expect(await stack.confirmation(_id), (
      pending: pending,
      published: published,
    ));
  }

  Future<void> expectReview({required bool confirmed, int epoch = 1}) async {
    await expectState(BeaconStatus.reviewOpen, pending: confirmed);
    final live = (await stack.closures.liveEpoch(_id))!;
    expect(live.epoch, epoch);
    expect(live.status, ClosureEpochStatus.evaluating);
    expect(live.finalizedAt, isNull);
    final members = await stack.closures.members(beaconId: _id, epoch: epoch);
    expect(members.map((m) => m.userId), unorderedEquals(_helpers));
    expect(
      members.where(ClosureCase.isVoter).map((m) => m.userId),
      unorderedEquals(_helpers),
    );
    expect(
      await rows(
        "SELECT user_id FROM public.beacon_closure_result WHERE beacon_id = '$_id'",
      ),
      isEmpty,
    );
  }

  Future<void> expectFinal({
    required bool confirmed,
    int epoch = 1,
    bool expired = false,
  }) async {
    await expectState(BeaconStatus.closed, published: confirmed);
    expect(await stack.closures.liveEpoch(_id), isNull);
    final latest = (await stack.closures.latestEpoch(_id))!;
    expect(latest.epoch, epoch);
    expect(latest.status, ClosureEpochStatus.finalized);
    expect(latest.finalizedAt, isNotNull);
    expect(
      latest.finalizeReason,
      (expired ? FinalizeReason.expired : FinalizeReason.authorCloseNow)
          .dbValue,
    );
    expect(
      await rows('''
SELECT actor_id, diff->>'reason' FROM public.beacon_activity_event
WHERE beacon_id = '$_id' AND type = $_lifecycle
  AND (diff->>'toStatus')::int = ${BeaconStatus.closed.smallintValue}
'''),
      [
        if (expired)
          [null, BeaconLifecycleChangeReason.closureExpired]
        else
          [_author, BeaconLifecycleChangeReason.authorCloseNow],
      ],
    );
  }

  Future<void> openReview({required bool? confirmed}) async {
    await admit(3);
    await close(confirmed: confirmed);
    await expectReview(confirmed: confirmed == true);
  }

  Future<void> finishReview({int epoch = 1, bool allDone = false}) async {
    await stack.closure.saveStory(
      authorId: _author,
      beaconId: _id,
      expectedEpoch: epoch,
      body: _story,
    );
    for (final helper in _helpers) {
      await stack.closure.saveOutcome(
        authorId: _author,
        beaconId: _id,
        expectedEpoch: epoch,
        helperId: helper,
        outcome: !allDone && helper == _helpers.last
            ? ClosureOutcome.notDone
            : ClosureOutcome.done,
      );
    }
    await expectLater(
      closeNow(epoch: epoch),
      _rejects(ClosureExceptionCode.notReady),
    );
    await stack.closure.toggleSupport(
      voterId: _helpers.first,
      beaconId: _id,
      expectedEpoch: epoch,
      targetId: _helpers[1],
      on: true,
    );
    await stack.closure.done(
      voterId: _helpers.first,
      beaconId: _id,
      expectedEpoch: epoch,
    );
    for (final helper in _helpers.skip(1)) {
      await stack.closure.skip(
        voterId: helper,
        beaconId: _id,
        expectedEpoch: epoch,
      );
    }
    expect(
      (await stack.closures.commits(_id)).map((c) => c.voterId),
      unorderedEquals(_helpers),
    );
  }

  // Compare business fields rather than generated IDs or wall-clock times.
  // Re-seeding with the same IDs also keeps receipt and ledger keys comparable.
  Future<Map<String, List<List<Object?>>>> effects() async => {
    'activity kinds': await rows('''
SELECT type, count(*) FROM public.beacon_activity_event
WHERE beacon_id = '$_id' GROUP BY type ORDER BY type
'''),
    'lifecycle': await rows('''
SELECT actor_id, visibility, diff FROM public.beacon_activity_event
WHERE beacon_id = '$_id' AND type = $_lifecycle ORDER BY diff::text
'''),
    'hierarchy': await rows('''
SELECT source_sequence, from_status, to_status, actor_user_id
FROM public.beacon_hierarchy_events WHERE source_beacon_id = '$_id' ORDER BY source_sequence
'''),
    'status lines': await rows('''
SELECT author_id, body, system_payload FROM public.beacon_room_message
WHERE beacon_id = '$_id' AND system_message_kind = ${BeaconRoomSystemMessageKind.statusChanged}
ORDER BY system_payload::text
'''),
    'receipts': await rows('''
SELECT account_id, source_event_key, category, kind, requires_action, presentation_key,
       presentation_payload, cleared_at IS NULL, settlement_kind, settled_at IS NULL
FROM public.notification_outbox WHERE beacon_id = '$_id' AND source_event_key LIKE 'closure_%'
ORDER BY account_id, source_event_key
'''),
    'members': await rows('''
SELECT epoch, user_id, active_at_open, departure, arrival_edge_id FROM public.beacon_closure_member
WHERE beacon_id = '$_id' ORDER BY epoch, user_id
'''),
    'commits': await rows(
      "SELECT voter_id FROM public.beacon_closure_commit WHERE beacon_id = '$_id' ORDER BY voter_id",
    ),
    'votes': await rows('''
SELECT voter_id, target_id, version FROM public.beacon_closure_support
WHERE beacon_id = '$_id' ORDER BY voter_id, target_id, version
'''),
    'outcomes': await rows(
      "SELECT helper_id, outcome FROM public.beacon_closure_outcome WHERE beacon_id = '$_id' ORDER BY helper_id",
    ),
    'results': await rows('''
SELECT user_id, outcome, band, draft_flag, helped, epoch FROM public.beacon_closure_result
WHERE beacon_id = '$_id' ORDER BY epoch, user_id
'''),
    'story': await rows(
      "SELECT body FROM public.beacon_closure_story WHERE beacon_id = '$_id'",
    ),
    'story messages': await rows('''
SELECT body FROM public.beacon_room_message WHERE beacon_id = '$_id'
AND system_message_kind = ${BeaconRoomSystemMessageKind.closureStory}
'''),
    'evidence': await rows('''
SELECT subject_user_id, object_user_id, kind, count, source_key, closure_epoch,
       related_user_id, retracted_at IS NULL, metadata
FROM public.trust_evidence WHERE beacon_id = '$_id' ORDER BY source_key
'''),
  };

  group('Direct close without members', () {
    for (final choice in [true, false, null]) {
      test(
        'closes without an epoch, success confirmation ${choice ?? 'omitted'}',
        () async {
          await close(confirmed: choice);
          await expectState(BeaconStatus.closed, published: choice == true);
          expect(await stack.closures.latestEpoch(_id), isNull);
        },
      );
    }
  });

  for (final confirmed in [true, false]) {
    group('Author confirmation $confirmed', () {
      test('two helpers settle immediately in epoch one', () async {
        await admit(2);
        await close(confirmed: confirmed);
        await expectFinal(confirmed: confirmed);
        final results = (await effects())['results']!;
        expect(results, hasLength(2));
        for (final (i, row) in results.indexed) {
          expect(row.take(4), [
            _helpers[i],
            ClosureOutcome.cantJudge.smallintValue,
            0,
            0,
          ]);
          expect(row[4], closeTo(0.35, 1e-9));
        }
      });

      test('Final check keeps the choice private through extension', () async {
        await openReview(confirmed: confirmed);
        final before = (await stack.closures.liveEpoch(_id))!;
        await stack.closure.extend(
          authorId: _author,
          beaconId: _id,
          expectedEpoch: 1,
        );
        await expectReview(confirmed: confirmed);
        final after = (await stack.closures.liveEpoch(_id))!;
        expect(after.closesAt.isAfter(before.closesAt), isTrue);
      });

      test(
        'closeNow publishes only the original choice after voting',
        () async {
          await openReview(confirmed: confirmed);
          await finishReview();
          await expectReview(confirmed: confirmed);
          await closeNow();
          await expectFinal(confirmed: confirmed);
        },
      );

      test(
        'a sweep waits for the deadline then settles without an actor',
        () async {
          await openReview(confirmed: confirmed);
          await stack.sweep.runDue();
          await expectReview(confirmed: confirmed);
          await expire();
          await stack.sweep.runDue();
          await expectFinal(confirmed: confirmed, expired: true);
          expect(
            await rows('''
SELECT actor_user_id FROM public.beacon_hierarchy_events
WHERE source_beacon_id = '$_id' AND to_status = ${BeaconStatus.closed.smallintValue}
'''),
            [
              [null],
            ],
          );
          // An author retry cannot take credit for, or revise, an expired close.
          await close(confirmed: !confirmed);
          await expectFinal(confirmed: confirmed, expired: true);
        },
      );

      test(
        'reopen clears the previous opt-in; epoch two uses ${confirmed ? 'a fresh opt-in' : 'the default'}',
        () async {
          await openReview(confirmed: true);
          await stack.closure.reopen(
            authorId: _author,
            beaconId: _id,
            expectedEpoch: 1,
          );
          await expectState(BeaconStatus.open);
          expect(await stack.closures.liveEpoch(_id), isNull);
          expect(
            (await stack.closures.latestEpoch(_id))!.status,
            ClosureEpochStatus.cancelled,
          );
          await close(confirmed: confirmed ? true : null);
          await expectReview(confirmed: confirmed, epoch: 2);
          await finishReview(epoch: 2);
          await closeNow(epoch: 2);
          await expectFinal(confirmed: confirmed, epoch: 2);
        },
      );

      for (final count in [0, 2, 3]) {
        test(
          'a repeated close cannot rewrite a closed result with $count helpers',
          () async {
            await admit(count);
            await close(confirmed: confirmed);
            if (count == 3) {
              await finishReview();
              await closeNow();
            }
            await expectState(BeaconStatus.closed, published: confirmed);
            final before = await effects();
            final epoch = await stack.closures.latestEpoch(_id);
            await close(confirmed: !confirmed);
            await expectState(BeaconStatus.closed, published: confirmed);
            if (confirmed) {
              await close(confirmed: null);
              await expectState(BeaconStatus.closed, published: true);
            }
            final after = await stack.closures.latestEpoch(_id);
            expect(after?.epoch, epoch?.epoch);
            expect(after?.finalizedAt, epoch?.finalizedAt);
            expect(await effects(), before);
          },
        );
      }

      test(
        'a second close during Final check cannot change the pending choice',
        () async {
          await openReview(confirmed: confirmed);
          final before = await effects();
          await expectLater(
            close(confirmed: !confirmed),
            _rejects(ClosureExceptionCode.wrongStatus),
          );
          await expectReview(confirmed: confirmed);
          expect(await effects(), before);
        },
      );
    });
  }

  group('Rejected success confirmations', () {
    Future<void> reject(
      Matcher rejection, {
      String actor = _author,
      BeaconStatus status = BeaconStatus.open,
    }) async {
      final before = await effects();
      await expectLater(close(confirmed: true, actor: actor), rejection);
      await expectState(status);
      expect(await stack.closures.latestEpoch(_id), isNull);
      expect(await effects(), before);
    }

    test('a non-author cannot confirm another person’s Request', () async {
      await reject(
        _rejects(ClosureExceptionCode.notAuthor),
        actor: _helpers.first,
      );
    });
    test('a Post cannot receive a Request result', () async {
      await seed(post: true);
      await reject(throwsBeaconNotRequest);
    });
    test('a cancelled Request cannot receive a result', () async {
      await PostPublishHarness.build(
        db,
        stack.env,
      ).beacons.beaconCancel(beaconId: _id, userId: _author);
      await reject(
        _rejects(ClosureExceptionCode.wrongStatus),
        status: BeaconStatus.cancelled,
      );
    });
  });

  test('deleting a confirmed direct closure withdraws publication', () async {
    await close(confirmed: true);
    await expectState(BeaconStatus.closed, published: true);
    expect(
      await PostPublishHarness.build(
        db,
        stack.env,
      ).beacons.deleteById(beaconId: _id, userId: _author),
      isTrue,
    );
    await expectStatus(BeaconStatus.deleted);
    expect((await stack.confirmation(_id)).published, isFalse);
  });

  test(
    'erasing the author during Final check prevents success even after expiry',
    () async {
      await openReview(confirmed: true);
      final erasure = buildUserErasureTestStack(
        db: db,
        userRepository: buildDefaultUserRepository(db),
        lifecycleEffects: stack.effects,
        attention: TransactionalAttentionCase(
          MutatingUnitOfWork(db),
          AttentionDispatchRepository(db, stack.logger),
        ),
      );
      expect(await erasure.erasureCase.deleteById(id: _author), isTrue);
      expect(
        await rows("SELECT id FROM public.\"user\" WHERE id = '$_author'"),
        isEmpty,
      );
      expect((await stack.confirmation(_id)).published, isFalse);
      await expire();
      await stack.sweep.runDue();
      expect((await stack.confirmation(_id)).published, isFalse);
    },
  );

  group('Transactional confirmation', () {
    for (final (count, path) in [
      (0, 'direct close'),
      (2, 'immediate settlement'),
      (3, 'opening Final check'),
    ]) {
      test('failed $path leaves no pending or published result', () async {
        await admit(count);
        final before = await effects();
        final original = count == 0
            ? BeaconStatus.open
            : BeaconStatus.enoughHelp;
        // Exercise the same fault first with the established close operation.
        for (final choice in [null, true]) {
          final fault = _FailBeforeCommit(db);
          final broken = RequestSuccessPgStack(db, unitOfWork: fault);
          await expectLater(
            closeRequest(
              broken.closure,
              authorId: _author,
              beaconId: _id,
              successConfirmed: choice,
            ),
            throwsA(same(fault.error)),
          );
          expect(fault.attempted, [
            if (count == 3) BeaconStatus.reviewOpen else BeaconStatus.closed,
          ]);
          await expectStatus(original);
          expect(await stack.closures.latestEpoch(_id), isNull);
          expect(await effects(), before);
        }
        await expectState(original);
      });
    }

    for (final expiry in [false, true]) {
      test(
        'failed ${expiry ? 'expiry' : 'closeNow'} keeps the opt-in pending for retry',
        () async {
          await openReview(confirmed: true);
          if (expiry) {
            await expire();
          } else {
            await finishReview();
          }
          final before = await effects();
          final fault = _FailBeforeCommit(db);
          final broken = RequestSuccessPgStack(db, unitOfWork: fault);
          if (expiry) {
            // runDue logs each failure and continues; prove it reached the fault.
            await broken.sweep.runDue();
          } else {
            await expectLater(
              broken.closure.closeNow(
                authorId: _author,
                beaconId: _id,
                expectedEpoch: 1,
              ),
              throwsA(same(fault.error)),
            );
          }
          expect(fault.attempted, [BeaconStatus.closed]);
          await expectReview(confirmed: true);
          expect(await effects(), before);
          if (expiry) {
            await stack.sweep.runDue();
          } else {
            await closeNow();
          }
          await expectFinal(confirmed: true, expired: expiry);
        },
      );
    }
  });

  group('Success is independent of settlement', () {
    for (final (count, path) in [
      (0, 'direct close'),
      (2, 'immediate settlement'),
      (3, 'closeNow'),
    ]) {
      test(
        '$path has the same history, receipts, votes and evidence with or without confirmation',
        () async {
          Future<Map<String, List<List<Object?>>>> settle({
            required bool? choice,
          }) async {
            await admit(count);
            await close(confirmed: choice);
            final confirmed = choice == true;
            if (count == 3) {
              await expectReview(confirmed: confirmed);
              await finishReview();
              await closeNow();
            }
            await expectState(BeaconStatus.closed, published: confirmed);
            return effects();
          }

          final baseline = await settle(choice: null);
          final transitions = count == 3 ? 2 : 1;
          // Admitting helpers also wrote the initial Enough help line and event.
          final history = transitions + (count == 0 ? 0 : 1);
          expect(baseline['lifecycle'], hasLength(history));
          expect(baseline['status lines'], hasLength(history));
          expect(baseline['hierarchy'], hasLength(transitions));
          expect(baseline['members'], hasLength(count));
          expect(baseline['results'], hasLength(count));
          // Finalization notifies helpers, not the closing author. Only
          // Final check also notifies the author and helpers at opening.
          final openedRecipients = count == 3 ? count + 1 : 0;
          expect(baseline['receipts'], hasLength(count + openedRecipients));
          if (count > 0) expect(baseline['evidence'], isNotEmpty);
          if (count == 3) {
            expect(baseline['commits'], hasLength(3));
            expect(baseline['votes'], isNotEmpty);
            expect(baseline['outcomes'], hasLength(3));
            expect(baseline['story'], [
              [_story],
            ]);
            expect(baseline['story messages'], [
              [_story],
            ]);
          }
          for (final choice in [false, true]) {
            await seed();
            expect(
              await settle(choice: choice),
              baseline,
              reason: 'confirmation $choice',
            );
          }
        },
      );
    }

    test(
      'all helpers done and a saved story do not imply author confirmation',
      () async {
        await openReview(confirmed: null);
        await finishReview(allDone: true);
        await expectReview(confirmed: false);
        await closeNow();
        expect(await stack.closures.story(_id), _story);
        final outcomes = await stack.closures.outcomes(_id);
        expect(outcomes, hasLength(3));
        expect(
          outcomes.map((o) => o.outcome),
          everyElement(ClosureOutcome.done),
        );
        await expectFinal(confirmed: false);
      },
    );

    test(
      'confirmed success preserves a notDone helper outcome and result',
      () async {
        await openReview(confirmed: true);
        await finishReview();
        await closeNow();
        await expectFinal(confirmed: true);
        final outcomes = await stack.closures.outcomes(_id);
        expect(
          outcomes.singleWhere((o) => o.helperId == _helpers.last).outcome,
          ClosureOutcome.notDone,
        );
        expect(
          await rows('''
SELECT outcome FROM public.beacon_closure_result
WHERE beacon_id = '$_id' AND user_id = '${_helpers.last}'
'''),
          [
            [ClosureOutcome.notDone.smallintValue],
          ],
        );
      },
    );
  });
}
