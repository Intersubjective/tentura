@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/domain/closure/closure_entities.dart';
import 'package:tentura_server/domain/closure/finalize_reason.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import '../mcp/mcp_tool_error_fixture.dart';
import 'dev_closure_expire_test_support.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';

const _qaAuthToken = 'closure-route-test-token';

Future<void> main() => DevPuppetPgFixture.register('closure_expiry', (fixture) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    final db = fixture();
    await createClosureTraceTables(db);
    await db.query('''
CREATE TABLE public.test_mcp_deadline_write (
  beacon_id text NOT NULL,
  epoch integer NOT NULL,
  statement text NOT NULL
)
''');
    await db.query(r'''
CREATE FUNCTION public.test_mcp_record_deadline_write() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO public.test_mcp_deadline_write (beacon_id, epoch, statement)
  VALUES (new.beacon_id, new.epoch, current_query());
  RETURN new;
END;
$$
''');
    await db.query('''
CREATE TRIGGER test_mcp_record_deadline_write
AFTER UPDATE ON public.beacon_closure
FOR EACH ROW WHEN (old.closes_at IS DISTINCT FROM new.closes_at)
EXECUTE FUNCTION public.test_mcp_record_deadline_write()
''');
    router = await DevMcpRouterFixture.start(
      registry: 'observe-closure-sweep',
      qaAuthToken: _qaAuthToken,
    );
  });

  setUp(() async {
    await _clearTrace(fixture());
  });

  test('default lapse refuses an open Request with no closure epoch', () async {
    final db = fixture();
    final puppet = await addMcpPuppet(db, 'open-request-author');
    final request = generateId('B');
    await db.query(
      '''
INSERT INTO public.beacon (id, user_id, title, description, status, published_at)
VALUES (@id, @author, 'Garden cleanup', '', @status, now())
''',
      {
        'id': request,
        'author': puppet.user,
        'status': BeaconStatus.open.smallintValue,
      },
    );
    await _expectLapseRefused(db, router, puppet.user, request);
  });

  test(
    'default lapse refuses a Request with a finalized closure epoch',
    () async {
      final db = fixture();
      final puppet = await addMcpPuppet(db, 'closed-request-author');
      final request = generateId('B');
      await db.query(
        '''
INSERT INTO public.beacon (id, user_id, title, description, status, published_at)
VALUES (@id, @author, 'Garden cleanup', '', @status, now() - interval '7 days')
''',
        {
          'id': request,
          'author': puppet.user,
          'status': BeaconStatus.closed.smallintValue,
        },
      );
      await db.query(
        '''
INSERT INTO public.beacon_closure
  (beacon_id, epoch, status, opened_at, closes_at, finalized_at, finalize_reason)
VALUES (@id, 1, @status, now() - interval '2 days', now() - interval '1 day',
        now() - interval '1 day', @reason)
''',
        {
          'id': request,
          'status': ClosureEpochStatus.finalized.dbValue,
          'reason': FinalizeReason.expired.dbValue,
        },
      );
      expectFinalizedByExpiry(await readClosure(db, request));

      await _expectLapseRefused(db, router, puppet.user, request);
    },
  );

  test(
    'default lapse finalizes an already-due epoch but refuses a replay',
    () async {
      final db = fixture();
      final puppet = await addMcpPuppet(db, 'overdue-closure-author');
      final request = await seedEvaluatingRequest(db, author: puppet.user);
      await db.query(
        '''
UPDATE public.beacon_closure SET closes_at = now() - interval '1 hour'
WHERE beacon_id = @id AND epoch = 1
''',
        {'id': request},
      );

      final response = await expireDevClosure(
        router,
        actor: puppet.user,
        requestId: request,
      );
      expectExpirySucceeded(response);
      expect(requireResult(response)['structuredContent'], {
        'request_id': request,
      });
      expectFinalizedByExpiry(await readClosure(db, request));

      await _clearTrace(db);
      await _expectLapseRefused(db, router, puppet.user, request);
    },
  );

  test(
    'a puppet author expires only the selected Request through one real sweep',
    () async {
      final db = fixture();
      final puppet = await addMcpPuppet(db, 'author');
      final request = await seedEvaluatingRequest(db, author: puppet.user);
      final other = await seedEvaluatingRequest(db, author: puppet.user);
      final otherBefore = await readClosure(db, other);
      expectNotDue(await readClosure(db, request));
      expectNotDue(otherBefore);

      final response = await expireDevClosure(
        router,
        actor: puppet.user,
        requestId: request,
      );

      final after = await readClosure(db, request);
      expect(after.status, 1, reason: response.body);
      expectExpirySucceeded(response);
      expectFinalizedByExpiry(after);
      expect(await readClosure(db, other), otherBefore);
      await _expectSingleRecentSweep(db, request, after.closesAt);
    },
  );

  test(
    'QA closure lapse sweeps only the live epoch with or without an explicit mode',
    () async {
      final db = fixture();
      final puppet = await addMcpPuppet(db, 'lapse-author');
      final other = await seedEvaluatingRequest(db, author: puppet.user);
      final otherBefore = await readClosure(db, other);
      expectNotDue(otherBefore);

      for (final mode in [null, 'lapse']) {
        await _clearTrace(db);
        final request = await seedEvaluatingRequest(
          db,
          author: puppet.user,
          reopened: true,
        );
        final cancelled = await readClosure(db, request);
        expect(cancelled.status, 2);
        final live = await readClosure(db, request, epoch: 2);
        expectNotDue(live);

        final response = await expireDevClosure(
          router,
          actor: puppet.user,
          requestId: request,
          mode: mode,
        );

        final after = await readClosure(db, request, epoch: 2);
        expect(after.status, 1, reason: 'mode $mode: ${response.body}');
        expectExpirySucceeded(response);
        expect(requireResult(response)['structuredContent'], {
          'request_id': request,
        });
        expectFinalizedByExpiry(after);
        expect(after.openedAt, live.openedAt);
        await _expectOneDeadlineWrite(db, request, epoch: 2);
        await _expectSingleRecentSweep(db, request, after.closesAt, epoch: 2);
        // Request status is shared across epochs and legitimately changes.
        final earlier = await readClosure(db, request);
        expect(earlier.status, cancelled.status);
        expect(earlier.openedAt, cancelled.openedAt);
        expect(earlier.closesAt, cancelled.closesAt);
        expect(await readClosure(db, other), otherBefore);
      }
    },
  );

  for (final (label, authorIsPuppet) in [
    ('an ordinary account', false),
    ('another puppet', true),
  ]) {
    test('a puppet cannot expire a Request authored by $label', () async {
      final db = fixture();
      final actor = await addMcpPuppet(db, 'actor-$authorIsPuppet');
      final author = authorIsPuppet
          ? (await addMcpPuppet(db, 'other-author')).user
          : await db.createUser();
      final request = await seedEvaluatingRequest(db, author: author);
      final before = await readClosure(db, request);
      expectNotDue(before);

      final response = await expireDevClosure(
        router,
        actor: actor.user,
        requestId: request,
      );
      expect(await readClosure(db, request), before);
      expect(
        await db.query('SELECT 1 FROM public.test_mcp_closure_call'),
        isEmpty,
      );
      expect(
        _refusal(response),
        anyOf(
          containsPair('code', matches(_authorMismatchCode)),
          containsPair('message', matches(_authorMismatchMessage)),
        ),
        reason:
            'The expiry tool must identify the author mismatch: ${response.body}',
      );

      final ownRequest = await seedEvaluatingRequest(db, author: actor.user);
      expectNotDue(await readClosure(db, ownRequest));
      expectExpirySucceeded(
        await expireDevClosure(
          router,
          actor: actor.user,
          requestId: ownRequest,
        ),
      );
      expectFinalizedByExpiry(await readClosure(db, ownRequest));
    });
  }

  test(
    'an ordinary author gets the same refusal as an unknown actor',
    () async {
      final db = fixture();
      final ordinary = await db.createUser();
      final request = await seedEvaluatingRequest(db, author: ordinary);
      final before = await readClosure(db, request);
      expectNotDue(before);

      final ordinaryError = _refusal(
        await expireDevClosure(
          router,
          actor: ordinary,
          requestId: request,
        ),
      );
      expect(await readClosure(db, request), before);
      final unknownError = _refusal(
        await expireDevClosure(
          router,
          actor: const Uuid().v4(),
          requestId: request,
        ),
      );
      expect(ordinaryError['code'], unknownError['code']);
      expect(ordinaryError['message'], unknownError['message']);
      expect(await readClosure(db, request), before);

      // Unknown actors can be refused before tool lookup; prove the tool works
      // for a valid actor rather than counting a missing tool as a refusal.
      final puppet = await addMcpPuppet(db, 'recognized-author');
      final puppetRequest = await seedEvaluatingRequest(
        db,
        author: puppet.user,
      );
      expectExpirySucceeded(
        await expireDevClosure(
          router,
          actor: puppet.user,
          requestId: puppetRequest,
        ),
      );
      expectFinalizedByExpiry(await readClosure(db, puppetRequest));
    },
  );

  test(
    'both QA entry points share one deadline update and preserve QA behaviour',
    () async {
      await _runQaClosureRegression();
      final db = fixture();
      final puppet = await addMcpPuppet(db, 'qa-parity');
      final qaRequest = await seedEvaluatingRequest(db, author: puppet.user);
      final mcpRequest = await seedEvaluatingRequest(db, author: puppet.user);
      expectNotDue(await readClosure(db, qaRequest));
      expectNotDue(await readClosure(db, mcpRequest));

      final qaResponse = await router.client
          .post(
            router.url.resolve('/_qa/integration/expire-closure'),
            headers: {
              'authorization': 'Bearer $_qaAuthToken',
              'content-type': 'application/json',
            },
            body: jsonEncode({'beaconId': qaRequest}),
          )
          .timeout(const Duration(seconds: 20));
      expect(qaResponse.statusCode, 200, reason: qaResponse.body);
      expect(jsonDecode(qaResponse.body), containsPair('beaconId', qaRequest));
      final qaAfter = await readClosure(db, qaRequest);
      expectFinalizedByExpiry(qaAfter);
      await _expectSingleRecentSweep(db, qaRequest, qaAfter.closesAt);
      expectNotDue(await readClosure(db, mcpRequest));
      final qaStatement = await _expectOneDeadlineWrite(db, qaRequest);

      _expectOneExpirySqlSource();

      await _clearTrace(db);
      expectExpirySucceeded(
        await expireDevClosure(
          router,
          actor: puppet.user,
          requestId: mcpRequest,
        ),
      );
      final mcpAfter = await readClosure(db, mcpRequest);
      expectFinalizedByExpiry(mcpAfter);
      await _expectSingleRecentSweep(db, mcpRequest, mcpAfter.closesAt);
      expect(
        await _expectOneDeadlineWrite(db, mcpRequest),
        qaStatement,
        reason: 'Both endpoints must execute the same deadline-update SQL',
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
});

final _authorMismatchCode = RegExp(
  r'(?:^|[_.-])(?:not[_-](?:the[_-])?author|author[_-](?:mismatch|only|required))$',
  caseSensitive: false,
);
final _authorMismatchMessage = RegExp(
  r'\b(?:only\b[^.!?]*\bauthor|not\b[^.!?]*\bauthor|must\b[^.!?]*\bauthor|'
  r'author\b[^.!?]*\b(?:only|required|mismatch))\b',
  caseSensitive: false,
);

Future<void> _runQaClosureRegression() async {
  // The outer test runner already holds the repository's cleanup lock, and
  // the child is bounded independently. A distinct DB name lets the normal
  // CI PG shard run the original suite concurrently.
  final run = await Process.run(
    'timeout',
    [
      '--kill-after=5s',
      '2m',
      Platform.resolvedExecutable,
      'test',
      '--reporter=expanded',
      '--concurrency=1',
      'test/api/controllers/qa_integration_controller_expire_closure_pg_test.dart',
      'test/api/controllers/qa_integration_controller_expire_closure_test.dart',
    ],
    environment: {
      'TENTURA_QA_EXPIRE_CLOSURE_PG_TEST_DB':
          'tentura_test_qa_expire_nested_${pid}_${DateTime.timestamp().microsecondsSinceEpoch}',
    },
  );
  final output = '${run.stdout}\n${run.stderr}';
  expect(run.exitCode, 0, reason: output);
  expect(output, contains('All tests passed'), reason: output);
  expect(output, isNot(contains('Postgres admin database not reachable')));
}

void _expectOneExpirySqlSource() {
  // Count source occurrences, even two in one file, independent of the full
  // statement emitted by the driver. This is the spec's shared-fixture grep.
  final expiry = RegExp(
    r'\bcloses_at\s*=\s*now\s*\(\s*\)\s*-\s*interval\b',
    caseSensitive: false,
  );
  final locations = [
    for (final entity in Directory('lib').listSync(recursive: true))
      if (entity is File && entity.path.endsWith('.dart'))
        for (final _ in expiry.allMatches(entity.readAsStringSync()))
          entity.path,
  ];
  expect(locations, ['lib/data/repository/closure_repository.dart']);
}

Future<void> _expectLapseRefused(
  DevPuppetPgFixture db,
  DevMcpRouterFixture router,
  String author,
  String request,
) async {
  Future<List<Object?>> snapshot() async => [
    for (final row in await db.query('''
SELECT to_jsonb(b)::text FROM public.beacon b ORDER BY b.id
'''))
      row.single,
    for (final row in await db.query('''
SELECT to_jsonb(c)::text FROM public.beacon_closure c ORDER BY c.beacon_id, c.epoch
'''))
      row.single,
  ];
  final before = await snapshot();
  final response = await expireDevClosure(
    router,
    actor: author,
    requestId: request,
  );
  final result = requireResult(response);
  final sweeps = await db.query(
    "SELECT kind FROM public.test_mcp_closure_call WHERE kind = 'sweep'",
  );
  expect(
    [result, sweeps.toList(), await snapshot()],
    [containsPair('isError', true), isEmpty, before],
    reason: response.body,
  );
  final refusal = _refusal(response);
  expect(refusal['code'], 'closure_not_evaluating');
  expect(refusal.containsKey('request_id'), isFalse, reason: response.body);
}

Future<void> _clearTrace(DevPuppetPgFixture db) async {
  await db.query('''
TRUNCATE public.test_mcp_closure_call, public.test_mcp_closure_sweep_observation,
         public.test_mcp_deadline_write
''');
}

Future<String> _expectOneDeadlineWrite(
  DevPuppetPgFixture db,
  String request, {
  int epoch = 1,
}) async {
  final writes = await db.query('''
SELECT beacon_id, epoch, statement FROM public.test_mcp_deadline_write
''');
  expect(writes, [
    [request, epoch, isA<String>().having((s) => s.trim(), 'SQL', isNotEmpty)],
  ]);
  return writes.single[2]! as String;
}

Future<void> _expectSingleRecentSweep(
  DevPuppetPgFixture db,
  String request,
  DateTime closesAt, {
  int epoch = 1,
}) async {
  expect(
    await db.query('''
SELECT kind, beacon_id, epoch, finalize_reason
FROM public.test_mcp_closure_call ORDER BY seq
'''),
    [
      ['expire', request, null, null],
      ['sweep', null, null, null],
      ['finalize', request, epoch, FinalizeReason.expired.dbValue],
    ],
    reason:
        'The shared deadline writer runs once before the real sweep, '
        'which is the only caller of finalize',
  );
  expect(
    await db.query(
      '''
SELECT status, closes_at, deadline_passed, deadline_recent
FROM public.test_mcp_closure_sweep_observation
WHERE beacon_id = @request AND epoch = @epoch
''',
      {'request': request, 'epoch': epoch},
    ),
    [
      [0, closesAt, true, true],
    ],
    reason: 'One sweep must see the epoch still evaluating and just due',
  );
}

Map<String, Object?> _refusal(http.Response response) {
  final envelope = requireJsonMap(jsonDecode(response.body));
  final Map<String, Object?> refusal;
  if (envelope['error'] case final Map<String, Object?> error) {
    expect(error['code'], isA<int>());
    requireRpcError(response, error['code']! as int);
    refusal = error;
  } else {
    final result = requireResult(response);
    expect(result['isError'], isTrue, reason: response.body);
    refusal = toolErrorDetails(result);
  }
  expect(
    refusal['code'],
    anyOf(
      isA<int>(),
      isA<String>().having((s) => s.trim(), 'code', isNotEmpty),
    ),
  );
  expect(
    refusal['message'],
    isA<String>().having((s) => s.trim(), 'message', isNotEmpty),
  );
  return refusal;
}
