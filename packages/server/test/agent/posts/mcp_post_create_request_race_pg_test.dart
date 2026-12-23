@Tags(['pg', 'multi-connection', 'repo-files'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../support/pg_wait.dart';
import 'mcp_post_create_request_fixture.dart';

/// Queues [first] and then [second] on the lock that orders every change of a
/// Post, and lets them go in that order.
Future<void> _inLockOrder(
  Lifecycle f,
  Future<void> Function() first,
  Future<void> Function() second,
) async {
  final databaseEnv = f.api.oauth.target.databaseEnv;
  final gate = await Connection.open(
    databaseEnv.pgEndpoint,
    settings: databaseEnv.pgEndpointSettings,
  );
  addTearDown(gate.close);
  final running = <Future<void>>[];
  var finished = false;
  await gate.runTx((tx) async {
    await tx.execute(
      "SELECT pg_advisory_xact_lock(hashtextextended('tentura.beacon_hierarchy.v1', 0))",
    );
    for (final (i, act) in [first, second].indexed) {
      running.add(act().whenComplete(() => finished = true));
      final clock = Stopwatch()..start();
      var waiting = 0;
      while (waiting <= i && !finished && clock.elapsed < kStableStateWait) {
        waiting =
            (await f.api.oauth.query('''
SELECT count(DISTINCT pid)::int FROM pg_locks
WHERE locktype = 'advisory' AND NOT granted
  AND database = (SELECT oid FROM pg_database WHERE datname = current_database())
''')).single.single!
                as int;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      if (waiting <= i) break;
    }
  });
  await Future.wait(running).timeout(kCompletionWait);
  expect(
    running,
    hasLength(2),
    reason: 'The first change must wait for the Post lock',
  );
}

Future<void> main() => lifecycleTests(
  'post_create_race',
  (fixture) {
    late Lifecycle f;
    late PostCircle circle;
    late KnowledgeViewer mover;
    late KnowledgeViewer driver;

    setUp(() async {
      f = fixture();
      circle = await PostCircle.create(f);
      mover = await circle.join('Mover');
      driver = await circle.join('Driver');
    });

    List<JsonObject> both() => [invitee(mover), invitee(driver)];

    /// The Post ended by its author, with one Request grown from it.
    Future<void> expectOneRequestUnderClosedPost(Grown grown) async {
      expect(grown.outcomes, [(mover.id, 'invited'), (driver.id, 'invited')]);
      expect(await circle.children(), [grown.id]);
      expect(
        (await circle.invitations(grown.id)).map((row) => row['invitee_id']),
        unorderedEquals([mover.id, driver.id]),
      );
      expect(await circle.status(), BeaconStatus.closed.smallintValue);
      final closed = (await circle.closedNotices()).single;
      expect(closed['reason'], 'closedByAuthor');
      expect(closed['child'], isNull);
      expect(await circle.childNotices(), hasLength(1));
    }

    test(
      'a member can grow a Request from a Post its author closed, and the closing stays as it was',
      () async {
        await circle.closeInApp();
        final post = await requestRows(f, circle.id);
        final grown = await circle.caller.grow(circle.id, invitees: both());
        await expectOneRequestUnderClosedPost(grown);
        expect((await requestRows(f, circle.id))['beacon'], post['beacon']);
      },
    );

    for (final closeFirst in [true, false]) {
      test(
        'closing the Post ${closeFirst ? 'just before' : 'just after'} a concurrent creation finishes both once',
        () async {
          late Grown grown;
          Future<void> grow() async =>
              grown = await circle.caller.grow(circle.id, invitees: both());
          await _inLockOrder(
            f,
            closeFirst ? circle.closeInApp : grow,
            closeFirst ? grow : circle.closeInApp,
          );
          await expectOneRequestUnderClosedPost(grown);
        },
        timeout: const Timeout(Duration(seconds: 90)),
      );
    }

    test(
      'the Post’s author closes it together with the creation',
      () async {
        await circle.host.policy(scopes: growScopes);
        final grown = await circle.host.grow(
          circle.id,
          invitees: both(),
          extra: {'close_post': true},
        );
        expect(await circle.children(), [grown.id]);
        expect(await circle.status(), BeaconStatus.closed.smallintValue);
        final closed = (await circle.closedNotices()).single;
        expect(closed['reason'], 'budded');
        expect(closed['child'], grown.id);
        expect((await circle.childNotices()).single['invited'], 2);
      },
    );

    test(
      'another member cannot close an open Post, and nothing of the Request remains',
      () async {
        final photo = await pinPhotoFact(circle.id, circle.host.id, 'Gate');
        // Removing re-stored files is queued work, not part of the Request.
        Future<JsonObject> remaining() async => (await workEffects(f))
          ..remove('image_object_gc')
          ..remove('objects');
        final before = await remaining();
        expectMcpRefusal(
          await circle.caller.call(
            createFromPostTool,
            growInput(
              circle.id,
              invitees: both(),
              extra: {
                'close_post': true,
                'fact_ids': [photo.id],
              },
            ),
          ),
          'post_unavailable',
        );
        expect(await remaining(), before);
        expect(await circle.status(), BeaconStatus.open.smallintValue);
        expect(await circle.caller.usage(), 0);
      },
    );

    test('a deleted Post is unavailable and nothing is created', () async {
      await f.api.oauth.query(
        'UPDATE public.beacon SET status = @status WHERE id = @id',
        {'status': BeaconStatus.deleted.smallintValue, 'id': circle.id},
      );
      final before = await workEffects(f);
      expectMcpRefusal(
        await circle.caller.call(
          createFromPostTool,
          growInput(circle.id, invitees: both()),
        ),
        'post_unavailable',
      );
      expect(await workEffects(f), before);
    });
  },
  connections: 5,
  admission: true,
);
