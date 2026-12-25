@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/data/service/task_worker.dart';
import 'package:tentura_server/domain/closure/iso_week_key.dart';
import 'package:tentura_server/domain/commitment/commitment_event_kind.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import '../mcp/mcp_tool_error_fixture.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';

const _tool = 'dev_request_deadline_advance';
const _reminder = 'deadlineReminder';

Future<void> main() => DevPuppetPgFixture.register('deadline', (fixture) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    // Give the shared scheduler a real row to preserve. The fixture owns the
    // connection and the router does not run a background worker.
    final tasks = TaskWorker(fixture().writer);
    await tasks.init();
    await tasks.schedule({
      'purpose': 'unrelated queued work',
    }, queue: 'unrelated');
    router = await DevMcpRouterFixture.start();
  });

  test(
    'tomorrow advances both deadline shapes without changing other state',
    () async {
      final db = fixture();
      final author = (await addMcpPuppet(db, 'tomorrow-deadline-author')).user;
      final now = await _dbNow(db);
      final oldDay = _tomorrow(now).add(const Duration(days: 6));
      for (final dateOnly in [false, true]) {
        final request = await _seedRequest(
          db,
          author: author,
          endAt: dateOnly ? oldDay : oldDay.add(const Duration(hours: 12)),
          deadlineDate: dateOnly ? _utcDate(oldDay) : null,
        );
        final before = await _sharedTimeState(db, request);
        final started = await _dbNow(db);
        _success(
          await _advance(router, author, request, 'before_due'),
          request,
        );
        final finished = await _dbNow(db);
        expect(await _sharedTimeState(db, request), before);
        final (endAt, date) = await _deadline(db, request);
        expect(endAt, isIn([_tomorrow(started), _tomorrow(finished)]));
        expect(date, dateOnly ? _utcDate(endAt) : isNull);
      }
    },
  );

  test('passing a date-only deadline moves its calendar date too', () async {
    final db = fixture();
    final author = (await addMcpPuppet(db, 'past-deadline-author')).user;
    final oldDay = _tomorrow(await _dbNow(db)).add(const Duration(days: 6));
    final request = await _seedRequest(
      db,
      author: author,
      endAt: oldDay,
      deadlineDate: _utcDate(oldDay),
    );
    final before = await _sharedTimeState(db, request);
    final started = await _dbNow(db);
    _success(await _advance(router, author, request, 'after_due'), request);
    final finished = await _dbNow(db);
    expect(await _sharedTimeState(db, request), before);
    final (endAt, date) = await _deadline(db, request);
    const offset = Duration(seconds: 1);
    expect(endAt.isBefore(started.subtract(offset)), isFalse);
    expect(endAt.isAfter(finished.subtract(offset)), isFalse);
    expect(date, _utcDate(endAt));
    expect(date, isNot(_utcDate(oldDay)));
  });

  for (final (phase, behavior) in [
    ('before_due', 'reminds only the selected Request’s committer tomorrow'),
    (
      'after_due',
      'nudges only the selected Request’s author and leaves it open',
    ),
  ]) {
    test('$phase $behavior, reporting the outbox before and after', () async {
      final db = fixture();
      final author = (await addMcpPuppet(db, '$phase-author')).user;
      final committer = (await addMcpPuppet(db, '$phase-helper')).user;
      final now = await _dbNow(db);
      final request = await _seedRequest(
        db,
        author: author,
        committer: committer,
        endAt: now.add(const Duration(days: 7)),
      );
      final dueTomorrow = await _seedRequest(
        db,
        author: author,
        committer: committer,
        endAt: _tomorrow(now).add(const Duration(hours: 12)),
      );
      final pastDue = await _seedRequest(
        db,
        author: author,
        endAt: now.subtract(const Duration(days: 1)),
      );
      final peersBefore = {
        for (final peer in [dueTomorrow, pastDue])
          peer: await _request(db, peer),
      };
      for (final peer in peersBefore.keys) {
        expect(await _outbox(db, peer), isEmpty);
      }
      for (final recipient in [author, committer, committer]) {
        await _seedPriorNotice(db, request, recipient);
      }
      final before = await _outbox(db, request);
      final beforeIds = before.map((row) => row.id).toSet();
      final beforeEvidence = before.map(_evidence).toList();
      expect(before, hasLength(3));
      final sharedTimeBefore = await _sharedTimeState(db, request);
      final callStarted = await _dbNow(db);
      final response = await _advance(router, author, request, phase);
      final dbNow = await _dbNow(db);
      expect(
        dbNow.difference(DateTime.timestamp()).abs(),
        lessThanOrEqualTo(const Duration(seconds: 5)),
        reason: 'The database clock stays aligned with UTC wall time',
      );

      expect(
        await _sharedTimeState(db, request),
        sharedTimeBefore,
        reason: 'Advancing a Request must not change shared time state',
      );
      final result = _success(response, request);
      final selected = await _request(db, request);
      final after = await _outbox(db, request);
      expect(after.map((row) => row.id), containsAll(beforeIds));
      final added = after.where((row) => !beforeIds.contains(row.id));
      expect(added, hasLength(1));
      final notice = added.single;
      if (phase == 'before_due') {
        final tomorrow = _tomorrow(callStarted);
        final followingDay = tomorrow.add(const Duration(days: 1));
        expect(selected.endAt.isBefore(tomorrow), isFalse);
        expect(selected.endAt.isBefore(followingDay), isTrue);
        expect(notice.kind, _reminder);
        expect(notice.accountId, committer);
        expect(
          notice.sourceKey,
          'deadline_reminder:$request:${tomorrow.toIso8601String()}',
        );
        expect(after.where((row) => row.kind == _reminder), hasLength(1));
        expect(
          after.where(
            (row) => row.kind == _reminder && row.accountId == author,
          ),
          isEmpty,
        );
      } else {
        expect(selected.endAt.isBefore(dbNow), isTrue);
        expect(
          selected.status,
          0,
          reason: 'Passing the deadline does not close the Request',
        );
        expect(notice.accountId, author);
        expect(notice.presentationKey, 'request_stale');
        expect(
          notice.sourceKey,
          isIn({
            'stale_request:$request:${isoWeekKey(callStarted)}',
            'stale_request:$request:${isoWeekKey(dbNow)}',
          }),
        );
        expect(notice.payload, containsPair('staleReason', 'deadlinePassed'));
        expect(
          notice.payload,
          containsPair(
            'endAt',
            DateTime.fromMillisecondsSinceEpoch(
              selected.endAt.millisecondsSinceEpoch,
              isUtc: true,
            ).toIso8601String(),
          ),
        );
        expect(after.where((row) => row.kind == _reminder), isEmpty);
      }

      expect(
        result['notifications_before'],
        unorderedEquals(beforeEvidence),
        reason:
            'Must report exactly the outbox evidence present before the call',
      );
      expect(
        result['notifications_after'],
        unorderedEquals(after.map(_evidence)),
      );
      expect(
        result['notifications_before'],
        isNot(contains(_evidence(notice))),
      );
      expect(
        result['notifications_after'],
        unorderedEquals([...beforeEvidence, _evidence(notice)]),
        reason: 'Must retain every prior receipt and add exactly the new one',
      );
      for (final MapEntry(key: peer, value: prior) in peersBefore.entries) {
        expect(
          await _request(db, peer),
          prior,
          reason: 'Unselected Request $peer',
        );
        expect(
          await _outbox(db, peer),
          isEmpty,
          reason: 'Unselected Request $peer',
        );
      }
    }, tags: ['timing']);

    test(
      'repeating $phase in the same notification period adds no duplicate',
      () async {
        final db = fixture();
        final author = (await addMcpPuppet(db, '$phase-repeat-author')).user;
        final committer = (await addMcpPuppet(db, '$phase-repeat-helper')).user;
        final request = await _seedRequest(
          db,
          author: author,
          committer: committer,
          endAt: (await _dbNow(db)).add(const Duration(days: 7)),
        );
        expect(await _outbox(db, request), isEmpty);
        _success(await _advance(router, author, request, phase), request);
        final first = await _outbox(db, request);
        expect(first, hasLength(1));
        final keyPrefix = phase == 'before_due'
            ? 'deadline_reminder'
            : 'stale_request';
        expect(first.single.sourceKey, startsWith('$keyPrefix:$request:'));

        _success(await _advance(router, author, request, phase), request);
        final repeated = await _outbox(db, request);
        expect(repeated.map(_evidence), [_evidence(first.single)]);
      },
    );
  }

  test(
    'invalid deadline arguments are rejected without changing any Request or notification',
    () async {
      final db = fixture();
      final author = (await addMcpPuppet(db, 'invalid-author')).user;
      final request = await _seedRequest(
        db,
        author: author,
        endAt: (await _dbNow(db)).add(const Duration(days: 7)),
      );
      final valid = {
        'act_as': author,
        'request_id': request,
        'phase': 'after_due',
      };
      final initial = await _snapshot(db);
      final responses = <String, http.Response>{};
      for (final (label, arguments) in [
        for (final key in valid.keys) ('missing $key', {...valid}..remove(key)),
        ('extra argument', {...valid, 'extra': 'unexpected'}),
        ('unknown phase', {...valid, 'phase': 'later'}),
      ]) {
        responses[label] = await router.call(_tool, arguments);
        expect(await _snapshot(db), initial, reason: label);
      }
      for (final MapEntry(key: label, value: response) in responses.entries) {
        final envelope = requireJsonMap(jsonDecode(response.body));
        if (envelope['error'] case final Map<String, Object?> error) {
          requireRpcError(response, -32602);
          expect(
            error['message'],
            'Invalid params',
            reason: '$label: ${response.body}',
          );
        } else {
          expect(
            requireResult(response)['isError'],
            isTrue,
            reason: '$label: ${response.body}',
          );
        }
      }
    },
  );

  for (final (label, isPuppet) in [
    ('another puppet', true),
    ('an ordinary account', false),
  ]) {
    test('a puppet cannot advance a Request owned by $label', () async {
      final db = fixture();
      final actor = (await addMcpPuppet(db, 'actor-$isPuppet')).user;
      final author = isPuppet
          ? (await addMcpPuppet(db, 'different-author')).user
          : await db.createUser();
      final deadline = (await _dbNow(db)).add(const Duration(days: 7));
      final request = await _seedRequest(db, author: author, endAt: deadline);
      final own = await _seedRequest(db, author: actor, endAt: deadline);
      final initial = await _snapshot(db);
      final refused = await _advance(router, actor, request, 'after_due');
      expect(await _snapshot(db), initial);
      _expectRefusal(refused, 'not_author');
      _success(await _advance(router, actor, own, 'after_due'), own);
      expect(
        (await _request(db, own)).endAt.isBefore(await _dbNow(db)),
        isTrue,
      );
    });
  }

  for (final (label, isPost) in [
    ('an unknown ID', false),
    ('a Post ID', true),
  ]) {
    test('advancing $label reports Request not found without writes', () async {
      final db = fixture();
      final author = (await addMcpPuppet(db, 'not-found-$isPost')).user;
      final id = isPost ? await _seedPost(db, author) : const Uuid().v4();
      final initial = await _snapshot(db);
      final refused = await _advance(router, author, id, 'after_due');
      expect(await _snapshot(db), initial);
      _expectRefusal(refused, 'request_not_found');
    });
  }
});

Future<http.Response> _advance(
  DevMcpRouterFixture router,
  String author,
  String request,
  String phase,
) => router.call(_tool, {
  'act_as': author,
  'request_id': request,
  'phase': phase,
});

Map<String, Object?> _success(http.Response response, String request) {
  final result = requireResult(response);
  expect(result['isError'], isNot(true), reason: response.body);
  final output = requireJsonMap(result['structuredContent']);
  expect(output['request_id'], request);
  return output;
}

void _expectRefusal(http.Response response, String code) {
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
  expect(toolErrorDetails(result), containsPair('code', code));
  expect(
    toolErrorDetails(result),
    containsPair(
      'message',
      isA<String>().having((value) => value.trim(), 'message', isNotEmpty),
    ),
  );
}

Future<DateTime> _dbNow(DevPuppetPgFixture db) async =>
    ((await db.query('SELECT now()')).single[0]! as DateTime).toUtc();

Future<Map<String, List<Object?>>> _sharedTimeState(
  DevPuppetPgFixture db,
  String selected,
) async => {
  'effective time settings': [
    for (final row in await db.query('''
SELECT name || '=' || setting FROM pg_settings
WHERE lower(name) IN ('timezone', 'timezone_abbreviations', 'datestyle', 'intervalstyle')
ORDER BY name
'''))
      row.single,
  ],
  // New server connections may pick up changes an already-open SQL observer
  // cannot see. Capture applicable persisted defaults, including custom GUCs.
  'database and role defaults': [
    for (final row in await db.query('''
SELECT to_jsonb(s)::text FROM pg_db_role_setting s
WHERE s.setdatabase IN (0, (SELECT oid FROM pg_database WHERE datname = current_database()))
  AND s.setrole IN (0, (SELECT oid FROM pg_roles WHERE rolname = current_user))
ORDER BY s.setdatabase, s.setrole
'''))
      row.single,
  ],
  'scheduled work': [
    for (final row in await db.query('''
SELECT to_jsonb(t)::text FROM public.tasks t ORDER BY t.id
'''))
      row.single,
  ],
  // updated_at is maintained by the beacon's normal update trigger. Every
  // other field must remain unchanged except the selected calendar deadline
  // when the Request has one.
  'Request state except the selected deadline and update stamp': [
    for (final row in await db.query(
      '''
SELECT (CASE WHEN b.id = @selected AND b.deadline_date IS NOT NULL
             THEN to_jsonb(b) - 'end_at' - 'updated_at' - 'deadline_date'
             WHEN b.id = @selected THEN to_jsonb(b) - 'end_at' - 'updated_at'
             ELSE to_jsonb(b) END)::text
FROM public.beacon b ORDER BY b.id
''',
      {'selected': selected},
    ))
      row.single,
  ],
};

DateTime _tomorrow(DateTime now) =>
    DateTime.utc(now.year, now.month, now.day + 1);

String _utcDate(DateTime instant) =>
    instant.toUtc().toIso8601String().split('T').first;

Future<(DateTime, String?)> _deadline(DevPuppetPgFixture db, String id) async {
  final row = (await db.query(
    'SELECT end_at, deadline_date::text FROM public.beacon WHERE id = @id',
    {'id': id},
  )).single;
  return ((row[0]! as DateTime).toUtc(), row[1] as String?);
}

Future<String> _seedRequest(
  DevPuppetPgFixture db, {
  required String author,
  required DateTime endAt,
  String? deadlineDate,
  String? committer,
}) async {
  final id = generateId('B');
  await db.query(
    '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, published_at, end_at, deadline_date)
VALUES (@id, @author, 'Garden cleanup', '', 0, 0, now(), @endAt, CAST(@date AS date))
''',
    {'id': id, 'author': author, 'endAt': endAt, 'date': deadlineDate},
  );
  if (committer != null) {
    await db.query(
      '''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, stake_state)
VALUES (@id, @committer, 2)
''',
      {'id': id, 'committer': committer},
    );
    await db.query(
      '''
INSERT INTO public.beacon_commitment_event (id, beacon_id, user_id, actor_user_id, kind)
VALUES (@event, @id, @committer, @author, @kind)
''',
      {
        'event': generateId('CE'),
        'id': id,
        'committer': committer,
        'author': author,
        'kind': CommitmentEventKind.acknowledged.smallintValue,
      },
    );
  }
  return id;
}

Future<String> _seedPost(DevPuppetPgFixture db, String author) async {
  final id = generateId('B');
  await db.query(
    '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, published_at, is_discoverable)
VALUES (@id, @author, '', '', 1, 0, now(), false)
''',
    {'id': id, 'author': author},
  );
  return id;
}

Future<void> _seedPriorNotice(
  DevPuppetPgFixture db,
  String id,
  String recipient,
) async {
  await db.query(
    '''
INSERT INTO public.notification_outbox (
  id, account_id, category, kind, priority, title, body, action_url,
  dedup_key, beacon_id, source_event_key, destination_kind, target_entity_id,
  presentation_key, presentation_payload, suppression_class, access_policy
) VALUES (
  gen_random_uuid()::text, @recipient, 'coordination', 'coordinationChanged', 'normal',
  'Request updated', 'Request status changed', '/attention', @key, @id, @key, 'beacon', @id,
  'request_status_changed', '{}'::jsonb, 'standard', 'beacon_content'
)
''',
    {
      'id': id,
      'recipient': recipient,
      'key': 'prior_status_change:${const Uuid().v4()}',
    },
  );
}

Future<({DateTime endAt, int status})> _request(
  DevPuppetPgFixture db,
  String id,
) async {
  final row = (await db.query(
    'SELECT end_at, status FROM public.beacon WHERE id = @id',
    {'id': id},
  )).single;
  return (endAt: (row[0]! as DateTime).toUtc(), status: row[1]! as int);
}

typedef _Notice = ({
  String id,
  String accountId,
  String kind,
  String? sourceKey,
  String? presentationKey,
  Object? payload,
});

Future<List<_Notice>> _outbox(DevPuppetPgFixture db, String id) async => [
  for (final row in await db.query(
    '''
SELECT account_id, kind, source_event_key, presentation_key, presentation_payload::text, id
FROM public.notification_outbox WHERE beacon_id = @id
''',
    {'id': id},
  ))
    (
      id: row[5]! as String,
      accountId: row[0]! as String,
      kind: row[1]! as String,
      sourceKey: row[2] as String?,
      presentationKey: row[3] as String?,
      payload: row[4] == null ? null : jsonDecode(row[4]! as String),
    ),
];

Map<String, Object?> _evidence(_Notice row) => {
  'account_id': row.accountId,
  'kind': row.kind,
  'source_event_key': row.sourceKey,
};

// Refusals must leave even unselected rows intact (including inserts/deletes).
Future<List<Object?>> _snapshot(DevPuppetPgFixture db) async => [
  for (final row in await db.query('''
SELECT to_jsonb(b)::text FROM public.beacon b ORDER BY b.id
'''))
    row.single,
  for (final row in await db.query('''
SELECT to_jsonb(n)::text FROM public.notification_outbox n ORDER BY n.id
'''))
    row.single,
];
