@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';
import 'dart:convert';

import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/consts/beacon_hierarchy_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/beacon_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/post_lock_repository.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/port/post_lock_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/use_case/post_bud_case.dart';
import 'package:tentura_server/domain/use_case/post_close_operation.dart';
import 'package:tentura_server/domain/use_case/post_expiry_sweep_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/post_forward_delivery_fixture.dart';

const _author = 'Uexpsweepauth01';
const _member = 'Uexpsweepmemb01';
const _users = [_author, _member];

const _expiredA = 'Bexpsweepold001';
const _expiredB = 'Bexpsweepold002';
const _future = 'Bexpsweepfut001';
const _request = 'Bexpsweepreq001';
const _child = 'Bexpsweepchd001';

/// The sweeper that closes every open Post whose lifetime ran out: only
/// Posts, only expired ones, each exactly once, and one bad row never blocks
/// the rest.
Future<void> main() async {
  await postDeliveryGroup(
    '$deferredPostAvailability through closure and recovery',
    'post_deferred_sweep',
    _deferredClosureTests,
  );
  await _expirySweepTests();
}

Future<void> _expirySweepTests() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_POST_EXPIRY_SWEEP_TEST_DB',
    defaultNamePrefix: 'tentura_test_post_expiry_sweep',
  );

  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  group('PostExpirySweepCase.runDue', () {
    late DisposablePgWriterSession session;
    late TenturaDb database;
    late Connection writer;
    late MutatingUnitOfWork uow;
    late PostCloseOperation close;
    late PostExpirySweepCase sweep;
    late _RecordingPostLock lock;
    late List<String> events;
    late List<LogRecord> severeLogs;
    late StreamSubscription<LogRecord> logSubscription;

    setUpAll(() async {
      session = await setUpDisposablePgWriter(target: target);
      writer = session.writer;
      database = openDisposablePgDatabase(target);
      uow = MutatingUnitOfWork(database);
      final beacons = BeaconRepository(database);
      close = PostCloseOperation(beacons);
      final logger = Logger('PostExpirySweepPgTest');
      severeLogs = [];
      logSubscription = logger.onRecord
          .where((record) => record.level >= Level.SEVERE)
          .listen(severeLogs.add);
      events = [];
      lock = _RecordingPostLock(PostLockRepository(database), events);
      sweep = PostExpirySweepCase(
        unitOfWork: uow,
        beaconRepository: beacons,
        postLock: lock,
        postClose: close,
        env: Env(environment: Environment.test, printEnv: false),
        logger: logger,
      );
    });

    setUp(() async {
      severeLogs.clear();
      events.clear();
      lock.failFor = null;
      sweep.afterSelect = null;
      await _seed(writer);
    });

    tearDownAll(() async {
      await logSubscription.cancel();
      await tearDownDisposablePgWriter(session: session, drift: database);
    });

    Future<int> status(String beaconId) async =>
        (await writer.execute(
              "SELECT status FROM public.beacon WHERE id = '$beaconId'",
            )).single.single!
            as int;

    Future<List<Map<String, Object?>>> notices(String beaconId) async {
      final rows = await writer.execute('''
SELECT system_payload FROM public.beacon_room_message
WHERE beacon_id = '$beaconId'
  AND system_message_kind = ${BeaconRoomSystemMessageKind.postClosed}
''');
      return [for (final row in rows) _json(row.single)];
    }

    Future<List<Map<String, Object?>>> lifecycleDiffs(String beaconId) async {
      final rows = await writer.execute('''
SELECT diff FROM public.beacon_activity_event
WHERE beacon_id = '$beaconId'
  AND type = ${BeaconActivityEventTypeBits.beaconLifecycleChanged}
''');
      return [for (final row in rows) _json(row.single)];
    }

    /// Installs [race] as the between-select-and-lock hook and records when it
    /// ran relative to the per-row locks.
    void raceBetweenSelectAndLock(Future<void> Function() race) {
      sweep.afterSelect = () {
        events.add('afterSelect');
        return race();
      };
    }

    test('closes exactly the expired open Posts, with a postExpired '
        'transition and one expired notice each', () async {
      await sweep.runDue();

      for (final id in [_expiredA, _expiredB]) {
        expect(await status(id), 6, reason: '$id closed');
        final diffs = await lifecycleDiffs(id);
        expect(diffs, hasLength(1), reason: '$id has one transition');
        expect(diffs.single['reason'], 'postExpired');
        expect(diffs.single['toStatus'], 6);
        final posted = await notices(id);
        expect(posted, hasLength(1), reason: '$id has one notice');
        expect(posted.single['reason'], 'expired');
      }
      expect(severeLogs, isEmpty);
    });

    test('leaves a Post with time left and a Request past its end date '
        'untouched', () async {
      await sweep.runDue();

      expect(await status(_future), 0);
      expect(await notices(_future), isEmpty);
      expect(await lifecycleDiffs(_future), isEmpty);
      expect(await status(_request), 0);
      expect(await notices(_request), isEmpty);
      expect(await lifecycleDiffs(_request), isEmpty);
    });

    test('a second run changes nothing', () async {
      await sweep.runDue();

      await sweep.runDue();

      for (final id in [_expiredA, _expiredB]) {
        expect(await status(id), 6);
        expect(await notices(id), hasLength(1));
        expect(await lifecycleDiffs(id), hasLength(1));
      }
      expect(await status(_future), 0);
      expect(severeLogs, isEmpty);
    });

    test('closes once a selected Post whose expiry was shortened further '
        'into the past between the candidate select and the lock', () async {
      // Shortening moves the Post to the front of the expiry order, so the
      // lock order proves the candidates were read before the shortening.
      raceBetweenSelectAndLock(
        () => writer.execute('''
UPDATE public.beacon SET expires_at = now() - interval '2 hours'
WHERE id = '$_expiredB'
'''),
      );

      await sweep.runDue();

      expect(events, ['afterSelect', 'lock:$_expiredA', 'lock:$_expiredB']);

      expect(await status(_expiredB), 6);
      final diffs = await lifecycleDiffs(_expiredB);
      expect(diffs, hasLength(1));
      expect(diffs.single['reason'], 'postExpired');
      final posted = await notices(_expiredB);
      expect(posted, hasLength(1));
      expect(posted.single['reason'], 'expired');
      expect(await status(_expiredA), 6);
      expect(severeLogs, isEmpty);
    });

    test('skips, without error, a Post that was closed by budding between '
        'the candidate select and the lock', () async {
      raceBetweenSelectAndLock(
        () => uow.run(
          actorUserId: _author,
          action: () => close.closeForBud(
            postId: _expiredA,
            childBeaconId: _child,
            title: 'Fix the fence',
            actorId: _author,
          ),
        ),
      );

      await sweep.runDue();

      // The budded Post is still locked after the race: it was a candidate
      // when selected, and was only found closed once the lock was held.
      expect(events, ['afterSelect', 'lock:$_expiredA', 'lock:$_expiredB']);

      expect(await status(_expiredA), 6);
      final posted = await notices(_expiredA);
      expect(posted, hasLength(1), reason: 'only the bud notice');
      expect(posted.single['reason'], 'budded');
      final diffs = await lifecycleDiffs(_expiredA);
      expect(diffs, hasLength(1));
      expect(diffs.single['reason'], isNot('postExpired'));
      expect(severeLogs, isEmpty, reason: 'a lost race is not an error');
      expect(await status(_expiredB), 6, reason: 'the rest of the batch ran');
      expect(await notices(_expiredB), hasLength(1));
    });

    test(
      'logs a row that fails and still closes the rest of the batch',
      () async {
        lock.failFor = _expiredA;

        await sweep.runDue();

        expect(
          await status(_expiredA),
          0,
          reason: 'the failed row rolled back',
        );
        expect(await notices(_expiredA), isEmpty);
        expect(await lifecycleDiffs(_expiredA), isEmpty);
        expect(await status(_expiredB), 6);
        expect(await notices(_expiredB), hasLength(1));
        expect(severeLogs, hasLength(1));
        expect(severeLogs.single.message, contains(_expiredA));
      },
    );
  });
}

void _deferredClosureTests(PostDeliveryFixture db) {
  test(
    'an unswept Post rejects a personal invite without revoking an earlier addressee',
    () async {
      final share = await db.publish();
      await db.connect(peer);
      await db.direct(share.post, peer);
      final members = await db.participants(share.post, peer);
      final edges = await db.edges(share.post, peer);
      expect(members, [
        fields({'role': 6, 'room_access': 3}),
      ]);
      expect(edges, hasLength(1));

      final root = (await db.lifecycle(share.post))['post_root_message_id'];
      expect(root, isA<String>());
      Future<void> expectArchiveKept() async {
        expect(await db.canRead(share.post, peer), isTrue);
        expect(
          await db.readPostRoot(share.post, peer),
          containsPair('id', root),
        );
        expect(await db.participants(share.post, peer), members);
        expect(await db.edges(share.post, peer), edges);
      }

      await expectArchiveKept();
      await db.makeUnavailable(share.post, PostUnavailable.expired);
      await expectArchiveKept();
      final merge = await db.redeem(share);
      expect(await db.lifecycle(share.post), containsPair('status', 0));
      await db.expectUnavailable(share.post, joiner, mergeId: merge);
      await expectArchiveKept();
      final lapsed = await db.snapshot(share.post, joiner);

      await getIt<PostExpirySweepCase>().runDue();
      expect(await db.lifecycle(share.post), containsPair('status', 6));
      await expectArchiveKept();
      await db.expectUnavailable(share.post, joiner, mergeId: merge);
      expect(await db.snapshot(share.post, joiner), lapsed);
    },
  );

  for (final bud in [false, true]) {
    test(
      'a personal invite lapses after ${bud ? 'budding closes the Post' : 'the author closes the Post'}',
      () async {
        final share = await db.publish();
        String? child;
        if (bud) {
          final result = await getIt<PostBudCase>().budFromPost(
            actorUserId: author,
            postId: share.post,
            clientCommandId: 'bud-greenhouse-request',
            title: 'Find volunteers for the greenhouse',
            closePost: true,
          );
          child = result.childBeaconId;
          expect(
            await db.rows(
              'SELECT kind, parent_beacon_id FROM public.beacon WHERE id = @id',
              {'id': child},
            ),
            [
              fields({'kind': 0, 'parent_beacon_id': share.post}),
            ],
          );
        } else {
          await db.makeUnavailable(share.post, PostUnavailable.closed);
        }
        expect(await db.lifecycle(share.post), containsPair('status', 6));
        final merge = await db.redeem(share);
        if (child != null) {
          expect(await db.edges(child, joiner), isEmpty);
          expect(await db.participants(child, joiner), isEmpty);
        }
        await db.expectUnavailable(share.post, joiner, mergeId: merge);
      },
    );
  }

  test(
    'delivery recovery after the deadline lapses the claim exactly once',
    () async {
      final share = await db.publish();
      final user = await getIt<UserRepositoryPort>()
          .createInvitedWithCredential(
            invitationId: share.invite,
            type: CredentialType.emailOtp,
            identifier: 'delayed-delivery@example.test',
            displayName: 'Avery',
          );
      final merge = await db.interruptAfterAcceptance(
        share,
        recipient: user.id,
      );
      expect(
        ((await db.lifecycle(share.post))['expires_at']! as DateTime).isAfter(
          DateTime.timestamp(),
        ),
        isTrue,
      );
      await db.makeUnavailable(share.post, PostUnavailable.expired);
      // Prove the worker can still process a deliverable claim in this batch.
      final live = await db.publish(contact: await db.createContact('Blair'));
      final liveMerge = await db.interrupt(live, recipient: peer);

      await db.sweep();
      expect(await db.lifecycle(share.post), containsPair('status', 0));
      await db.expectUnavailable(share.post, user.id, mergeId: merge);
      await db.expectDelivered(live.post, liveMerge, recipient: peer);
      final settled = await db.snapshot(share.post, user.id);

      await db.sweep();
      expect(await db.snapshot(share.post, user.id), settled);
      await db.expectUnavailable(share.post, user.id, mergeId: merge);
    },
  );
}

Map<String, Object?> _json(Object? value) => switch (value) {
  final Map<String, Object?> map => map,
  final String text => jsonDecode(text) as Map<String, Object?>,
  _ => throw StateError('Not JSON: $value'),
};

Future<void> _seed(Connection writer) async {
  await writer.execute('''
TRUNCATE TABLE
  public.beacon_hierarchy_deliveries,
  public.beacon_hierarchy_events,
  public.notification_outbox,
  public.attention_occurrence_recipient,
  public.attention_occurrence,
  public.inbox_item,
  public.beacon_activity_event,
  public.beacon_room_message_reaction,
  public.beacon_room_message,
  public.beacon_forward_edge,
  public.beacon_participant,
  public.beacon,
  public."user"
CASCADE
''');
  for (var i = 0; i < _users.length; i++) {
    await writer.execute(
      Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
      parameters: {'id': _users[i], 'key': pgTestPublicKey('expsweep', i + 1)},
    );
  }
  // Two open Posts that expired, the older one first.
  for (final (id, ago) in [(_expiredA, 90), (_expiredB, 30)]) {
    await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, forward_policy,
   is_discoverable, published_at, expires_at)
VALUES ('$id', '$_author', '', '', 0, 1, 1, false,
        now() - interval '1 day', now() - interval '$ago minutes')
''');
    await writer.execute('''
INSERT INTO public.beacon_forward_edge (id, beacon_id, sender_id, recipient_id)
VALUES ('F${id.substring(1)}', '$id', '$_author', '$_member')
''');
  }
  // An open Post with a day left to live.
  await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, forward_policy,
   is_discoverable, published_at, expires_at)
VALUES ('$_future', '$_author', '', '', 0, 1, 1, false,
        now() - interval '1 hour', now() + interval '23 hours')
''');
  // A Request whose end date has passed: Requests are not swept.
  await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, published_at, end_at)
VALUES ('$_request', '$_author', 'Request', '', 0, 0,
        now() - interval '2 days', now() - interval '1 day')
''');
  // The Request that buds out of the first expired Post mid-sweep.
  await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, parent_beacon_id,
   is_discoverable, published_at)
VALUES ('$_child', '$_member', 'Fix the fence', '', 0, 0, '$_expiredA', false,
        now())
''');
}

/// Delegates to the real lock and records every acquisition, so a test can
/// tell when a race hook ran relative to the per-row locks.
final class _RecordingPostLock implements PostLockPort {
  _RecordingPostLock(this._inner, this._events);

  final PostLockPort _inner;
  final List<String> _events;

  /// Beacon id whose lock attempt fails, to exercise the per-row error path.
  String? failFor;

  @override
  Future<void> lockForPostDelivery(
    String beaconId, {
    required String senderId,
  }) async => throw StateError('Expiry must take the hierarchy lock');

  @override
  Future<void> lockForPostMutation(String beaconId) async {
    _events.add('lock:$beaconId');
    if (beaconId == failFor) throw StateError('lock failed for $beaconId');
    await _inner.lockForPostMutation(beaconId);
  }
}
