@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/consts/beacon_hierarchy_consts.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import '../mcp/mcp_tool_error_fixture.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';

const _tool = 'dev_post_expire';
const _defaultLifetime = Duration(hours: 72);

Future<void> main() => DevPuppetPgFixture.register('post_expire', (fixture) {
  group('QA Post expiry', () {
    late DevMcpRouterFixture router;
    late DevPuppetPgFixture db;
    late String actor;
    setUpAll(() async {
      db = fixture();
      actor = (await addMcpPuppet(db, 'post-author')).user;
      router = await DevMcpRouterFixture.start();
    });

    test('closes only the selected Post without changing shared time', () async {
      final publishedAt = await _dbNow(db);
      final expiresAt = publishedAt.add(_defaultLifetime);
      final selected = await _seedPost(db, actor, expiresAt: expiresAt);
      final peer = await _seedPost(db, actor, expiresAt: expiresAt);
      final other = await db.createUser();
      final pastExpiry = publishedAt.subtract(const Duration(hours: 1));
      final overdue = await _seedPost(db, other, expiresAt: pastExpiry);
      final deadline = publishedAt.add(const Duration(days: 7));
      final request = await _seedRequest(db, other, deadline);
      final defaultBefore = await _seedPost(db, other);
      final lifetimeBefore = await _lifetime(db, defaultBefore);
      expect(lifetimeBefore, _defaultLifetime);
      expect(await _openState(db, selected), [0, expiresAt]);
      expect(await _openState(db, peer), [0, expiresAt]);
      expect(await _openState(db, overdue), [0, pastExpiry]);
      expect(await _requestState(db, request), [0, deadline]);
      final peerBefore = await _snapshot(db, id: peer);
      final overdueBefore = await _snapshot(db, id: overdue);

      _expectSuccess(await _expire(router, actor, selected), selected);

      await _expectExpired(db, selected);
      expect(
        await _snapshot(db, id: peer),
        peerBefore,
        reason:
            'The same-lifetime Post stays open with no new events or messages',
      );
      expect(
        await _snapshot(db, id: overdue),
        overdueBefore,
        reason: 'The overdue Post owned by someone else is not swept',
      );
      expect(await _requestState(db, request), [0, deadline]);
      expect(
        (await _dbNow(db)).difference(DateTime.timestamp()).abs(),
        lessThanOrEqualTo(const Duration(seconds: 5)),
        reason: 'Database time remains aligned with wall time',
      );
      final defaultAfter = await _seedPost(db, other);
      expect(await _lifetime(db, defaultAfter), lifetimeBefore);
    }, tags: ['timing']);

    test('refuses a second expiry without duplicating the close', () async {
      final post = await _seedPost(db, actor);
      _expectSuccess(await _expire(router, actor, post), post);
      await _expectExpired(db, post);
      final before = await _snapshot(db);

      final refused = await _expire(router, actor, post);

      expect(await _snapshot(db), before);
      _expectRefusal(refused, 'post_not_open');
      await _expectExpired(db, post);
    });

    for (final (label, puppet) in [
      ('another puppet', true),
      ('an ordinary account', false),
    ]) {
      test('refuses a Post owned by $label without writes', () async {
        final owner = puppet
            ? (await addMcpPuppet(db, 'other-post-author')).user
            : await db.createUser();
        final post = await _seedPost(db, owner);
        final before = await _snapshot(db);

        final refused = await _expire(router, actor, post);

        expect(await _snapshot(db), before);
        _expectRefusal(refused, 'not_author');
      });
    }

    for (final (label, isRequest) in [
      ('an unknown UUID', false),
      ('a Request ID', true),
    ]) {
      test('reports Post not found for $label without writes', () async {
        final id = isRequest
            ? await _seedRequest(
                db,
                actor,
                (await _dbNow(db)).add(const Duration(days: 7)),
              )
            : const Uuid().v4();
        final before = await _snapshot(db);

        final refused = await _expire(router, actor, id);

        expect(await _snapshot(db), before);
        _expectRefusal(refused, 'post_not_found');
      });
    }

    for (final label in [
      'missing act_as',
      'missing post_id',
      'extra property',
    ]) {
      test('rejects $label without writes', () async {
        final post = await _seedPost(db, actor);
        final before = await _snapshot(db);

        final response = await router.call(_tool, {
          if (label != 'missing act_as') 'act_as': actor,
          if (label != 'missing post_id') 'post_id': post,
          if (label == 'extra property') 'extra': 'unexpected',
        });

        expect(await _snapshot(db), before);
        final envelope = requireJsonMap(jsonDecode(response.body));
        if (envelope['error'] case final Map<String, Object?> error) {
          requireRpcError(response, -32602);
          expect(error['message'], 'Invalid params');
        } else {
          expect(
            requireResult(response)['isError'],
            isTrue,
            reason: response.body,
          );
        }

        // Missing act_as can be rejected by the router even for an unknown
        // tool. Prove that correcting the arguments works on the same Post.
        _expectSuccess(await _expire(router, actor, post), post);
      });
    }
  });
});

Future<http.Response> _expire(
  DevMcpRouterFixture router,
  String actor,
  String id,
) => router.call(_tool, {'act_as': actor, 'post_id': id});

void _expectSuccess(http.Response response, String id) {
  final result = requireResult(response);
  expect(result['isError'], isNot(true), reason: response.body);
  expect(result['structuredContent'], containsPair('post_id', id));
}

void _expectRefusal(http.Response response, String code) {
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
  expect(toolErrorDetails(result), containsPair('code', code));
}

Future<void> _expectExpired(DevPuppetPgFixture db, String id) async {
  final post = (await db.query(
    'SELECT status, expires_at <= now() FROM public.beacon WHERE id = @id',
    {'id': id},
  )).single;
  expect(post.toList(), [6, true]);

  final transitions = await db.query(
    '''
SELECT diff::text, actor_id FROM public.beacon_activity_event
WHERE beacon_id = @id
  AND type = ${BeaconActivityEventTypeBits.beaconLifecycleChanged}
''',
    {'id': id},
  );
  expect(transitions, hasLength(1));
  expect(transitions.single[1], isNull, reason: 'Expiry is a system action');
  final diff = requireJsonMap(jsonDecode(transitions.single[0]! as String));
  expect(diff, containsPair('fromStatus', 0));
  expect(diff, containsPair('toStatus', 6));
  expect(diff, containsPair('reason', 'postExpired'));

  final notices = await db.query(
    '''
SELECT system_payload->>'reason' FROM public.beacon_room_message
WHERE beacon_id = @id
  AND system_message_kind = ${BeaconRoomSystemMessageKind.postClosed}
''',
    {'id': id},
  );
  expect(notices.map((row) => row.single), ['expired']);
}

Future<DateTime> _dbNow(DevPuppetPgFixture db) async =>
    (await db.query('SELECT now()')).single.single! as DateTime;

Future<List<Object?>> _openState(DevPuppetPgFixture db, String id) async =>
    (await db.query(
      'SELECT status, expires_at FROM public.beacon WHERE id = @id',
      {'id': id},
    )).single.toList();

Future<List<Object?>> _requestState(DevPuppetPgFixture db, String id) async =>
    (await db.query(
      'SELECT status, end_at FROM public.beacon WHERE id = @id',
      {'id': id},
    )).single.toList();

Future<Duration> _lifetime(DevPuppetPgFixture db, String id) async {
  final row = (await db.query(
    'SELECT published_at, expires_at FROM public.beacon WHERE id = @id',
    {'id': id},
  )).single;
  return (row[1]! as DateTime).difference(row[0]! as DateTime);
}

Future<String> _seedPost(
  DevPuppetPgFixture db,
  String author, {
  DateTime? expiresAt,
}) async {
  final id = generateId('B');
  await db.query(
    '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable, published_at
   ${expiresAt == null ? '' : ', expires_at'})
VALUES (@id, @author, '', '', 1, 0, false,
        ${expiresAt == null ? 'now()' : '@publishedAt, @expiresAt'})
''',
    {
      'id': id,
      'author': author,
      if (expiresAt != null) ...{
        'publishedAt': expiresAt.subtract(_defaultLifetime),
        'expiresAt': expiresAt,
      },
    },
  );
  return id;
}

Future<String> _seedRequest(
  DevPuppetPgFixture db,
  String author,
  DateTime deadline,
) async {
  final id = generateId('B');
  await db.query(
    '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, published_at, end_at)
VALUES (@id, @author, 'Garden cleanup', '', 0, 0, now(), @deadline)
''',
    {'id': id, 'author': author, 'deadline': deadline},
  );
  return id;
}

// Snapshot by Post for isolation checks and across all rows for refusals.
Future<Map<String, List<Object?>>> _snapshot(
  DevPuppetPgFixture db, {
  String? id,
}) async => {
  for (final (table, key) in [
    ('beacon', 'id'),
    ('beacon_activity_event', 'beacon_id'),
    ('beacon_room_message', 'beacon_id'),
  ])
    table: [
      for (final row in await db.query(
        '''
SELECT to_jsonb(t)::text FROM public.$table t
${id == null ? '' : 'WHERE t.$key = @id'}
ORDER BY t.id
''',
        {if (id != null) 'id': id},
      ))
        row.single,
    ],
};
