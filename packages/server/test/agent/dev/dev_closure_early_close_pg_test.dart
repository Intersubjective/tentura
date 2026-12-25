@Tags(['pg'])
library;

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/closure/finalize_reason.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import 'dev_closure_expire_test_support.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';

const _earlyClose = 'early_close';

Future<void> main() => DevPuppetPgFixture.register('closure_aging', (fixture) {
  group('QA closure aging', () {
    late DevPuppetPgFixture db;
    late DevMcpRouterFixture router;
    late String actor;
    setUpAll(() async {
      db = fixture();
      await createClosureTraceTables(db);
      actor = (await addMcpPuppet(db, 'aging-author')).user;
      router = await DevMcpRouterFixture.start(
        registry: 'observe-closure-sweep',
      );
    });

    setUp(() async {
      await db.query('TRUNCATE public.test_mcp_closure_call');
    });

    test(
      'unlocks Finish now without closing or sweeping any epoch',
      () async {
        final request = await seedEvaluatingRequest(
          db,
          author: actor,
          reopened: true,
          voterCount: 3,
        );
        final peer = await seedEvaluatingRequest(db, author: actor);
        final due = await seedEvaluatingRequest(
          db,
          author: await db.createUser(),
        );
        await db.query(
          '''
UPDATE public.beacon_closure SET closes_at = now() - interval '1 hour'
WHERE beacon_id = @request
''',
          {'request': due},
        );
        final dueBefore = await readClosure(db, due);
        expect(dueBefore.status, 0);
        expect(dueBefore.closesAt.isBefore(DateTime.timestamp()), isTrue);
        final peerBefore = await readClosure(db, peer);
        expectNotDue(peerBefore);
        final cancelledBefore = await readClosure(db, request);
        expect(cancelledBefore.status, 2);
        final liveBefore = await readClosure(db, request, epoch: 2);
        expectNotDue(liveBefore);

        final closure = getIt<ClosureCase>();
        final stateBefore = await closure.state(
          viewerId: actor,
          beaconId: request,
        );
        expect(stateBefore.epoch, 2);
        expect(stateBefore.members, hasLength(3));
        expect(stateBefore.outcomes, hasLength(3));
        expect(stateBefore.canCloseNow, isFalse);
        expect(stateBefore.earlyCloseAt?.isAfter(DateTime.timestamp()), isTrue);
        Future<void> finishNow() => closure.closeNow(
          authorId: actor,
          beaconId: request,
          expectedEpoch: 2,
        );
        await expectLater(
          finishNow(),
          throwsA(
            isA<ClosureException>().having(
              (e) => e.closureCode,
              'closure code',
              ClosureExceptionCode.notReady,
            ),
          ),
        );
        expect(await readClosure(db, request, epoch: 2), liveBefore);

        final response = await expireDevClosure(
          router,
          actor: actor,
          requestId: request,
          mode: _earlyClose,
        );

        final aged = await readClosure(db, request, epoch: 2);
        expectNotDue(aged);
        expect(aged.closesAt, liveBefore.closesAt);
        expect(await readClosure(db, request), cancelledBefore);
        expect(await readClosure(db, peer), peerBefore);
        expect(await readClosure(db, due), dueBefore);
        expect(
          await db.query('''
SELECT kind FROM public.test_mcp_closure_call WHERE kind IN ('sweep', 'finalize')
'''),
          isEmpty,
        );
        expect(
          (await db.query(
            '''
SELECT opened_at <= now() - interval '48 hours'
FROM public.beacon_closure WHERE beacon_id = @request AND epoch = 2
''',
            {'request': request},
          )).single.single,
          isTrue,
          reason: response.body,
        );
        _expectAged(response, request);

        final stateAfter = await closure.state(
          viewerId: actor,
          beaconId: request,
        );
        expect(stateAfter.epoch, stateBefore.epoch);
        expect(stateAfter.canCloseNow, isTrue);
        expect(stateAfter.earlyCloseAt?.isAfter(DateTime.timestamp()), isFalse);

        await finishNow();
        final finished = await readClosure(db, request, epoch: 2);
        expect(finished.status, 1);
        expect(finished.finalizeReason, FinalizeReason.authorCloseNow.dbValue);
        expect(finished.finalizedAt, isNotNull);
      },
    );

    test(
      'invalid modes leave all epochs unchanged and a valid retry ages the Request',
      () async {
        final request = await seedEvaluatingRequest(db, author: actor);
        final before = await _snapshot(db);

        final response = await expireDevClosure(
          router,
          actor: actor,
          requestId: request,
          mode: 'soon',
        );

        requireRpcError(response, -32602);
        expect(await _snapshot(db), before);
        // Rejecting every mode would satisfy the invalid-input check alone.
        _expectAged(
          await expireDevClosure(
            router,
            actor: actor,
            requestId: request,
            mode: _earlyClose,
          ),
          request,
        );
      },
    );

    for (final (label, authorIsPuppet) in [
      ('another puppet', true),
      ('an ordinary account', false),
    ]) {
      test('refuses a Request owned by $label without writes', () async {
        final author = authorIsPuppet
            ? (await addMcpPuppet(db, 'other-aging-author')).user
            : await db.createUser();
        final request = await seedEvaluatingRequest(db, author: author);
        final before = await _snapshot(db);

        final response = await expireDevClosure(
          router,
          actor: actor,
          requestId: request,
          mode: _earlyClose,
        );

        expect(await _snapshot(db), before);
        _expectRefusal(response, 'not_author');
      });
    }

    for (final (label, isPost) in [
      ('a Post', true),
      ('an unknown ID', false),
    ]) {
      test(
        'reports Request not found for $label without writes',
        () async {
          // Include a valid epoch so an unscoped update cannot pass.
          await seedEvaluatingRequest(db, author: actor);
          final id = generateId('B');
          if (isPost) {
            await db.query(
              '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES (@id, @author, '', '', @kind, 0, false, now())
''',
              {'id': id, 'author': actor, 'kind': BeaconKind.post.value},
            );
          }
          final before = await _snapshot(db);

          final response = await expireDevClosure(
            router,
            actor: actor,
            requestId: id,
            mode: _earlyClose,
          );

          expect(await _snapshot(db), before);
          _expectRefusal(response, 'request_not_found');
        },
      );
    }

    test(
      'refuses a Request whose only epoch is already finalized',
      () async {
        final request = await seedEvaluatingRequest(db, author: actor);
        await getIt<ClosureCase>().closeNow(authorId: actor, beaconId: request);
        expect((await readClosure(db, request)).status, 1);
        final before = await _snapshot(db);

        final response = await expireDevClosure(
          router,
          actor: actor,
          requestId: request,
          mode: _earlyClose,
        );

        expect(await _snapshot(db), before);
        _expectRefusal(response, 'closure_not_evaluating');
      },
    );
  });
});

Future<List<Object?>> _snapshot(DevPuppetPgFixture db) async => [
  for (final row in await db.query('''
SELECT to_jsonb(c)::text FROM public.beacon_closure c ORDER BY beacon_id, epoch
'''))
    row.single,
];

void _expectAged(http.Response response, String request) {
  final result = requireResult(response);
  expect(result['isError'], isNot(true), reason: response.body);
  expect(result['structuredContent'], {'request_id': request});
}

void _expectRefusal(http.Response response, String code) {
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
  expect(toolErrorDetails(result), containsPair('code', code));
}
