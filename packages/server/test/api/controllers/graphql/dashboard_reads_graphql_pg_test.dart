@Tags(['pg'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';

import '../../../support/dashboard_event_source_pg_fixture.dart'
    show activateDashboard;
import '../../../support/field_events_pg_fixture.dart';

const _a = 'Bdashboard001';
const _b = 'Bdashboard002';
const _c = 'Bdashboard003';
const _old = "now() - interval '400 days'";
const _unknownKey = 'never-existing-event';
const _read = 'dashboardEventRead';
const _open = 'dashboardRequestOpen';
const _all = 'dashboardEventsReadAll';
const _undo = 'dashboardReadUndo';
const _commandArgs = {
  _read: ['eventKey', 'operationId'],
  _open: ['beaconId', 'selection', 'operationId'],
  _all: ['selection', 'operationId'],
  _undo: ['receipt', 'operationId'],
};
const _eventFields = '''
  key type beaconId title occurredAt authorId authorName
  authorImage { id author_id hash width height }
''';
const _snapshotQuery =
    r'''
query DashboardEvents($displayedRequestIds: [String!], $continuation: String) {
  dashboardEvents(displayedRequestIds: $displayedRequestIds, continuation: $continuation) {
    totalUnread openNew unreadRequestIds selection continuation
    events {
'''
    '$_eventFields } } }';

// The original client document, with its imported fragment appended as sent
// to the endpoint (including created_at, which the Dashboard need not ask for).
const _legacyQuery = '''
query ConstellationFieldEventsFetch {
  constellationFieldEvents {
    capped
    events {
      key
      type
      beaconId
      title
      occurredAt
      authorId
      authorName
      authorImage {
        ...ImageModelV2
      }
    }
  }
}
fragment ImageModelV2 on v2_image {
  id
  hash
  height
  width
  author_id
  created_at
}
''';

typedef _Json = Map<String, Object?>;

extension on _Json {
  String text(String name) => this[name]! as String;
  List<_Json> get events => (this['events']! as List<Object?>).cast<_Json>();
  Iterable<String> get keysOfEvents => events.map((e) => e.text('key'));
}

String _batchId(int i) => 'Bdash${i.toString().padLeft(8, '0')}';

String _type(_Json json) => switch (json['kind']) {
  'NON_NULL' => '${_type(json['ofType']! as _Json)}!',
  'LIST' => '[${_type(json['ofType']! as _Json)}]',
  _ => json.text('name'),
};

Map<String, String> _arguments(_Json field) => {
  for (final arg in (field['args']! as List<Object?>).cast<_Json>())
    arg.text('name'): _type(arg['type']! as _Json),
};

void _event(
  _Json event, {
  required String id,
  required String type,
  required DateTime instant,
  String title = fieldTitle,
  String author = fieldAuthor,
  String authorName = 'Анна',
  _Json? image = fieldAvatar,
}) {
  expect(event, {
    'key': isA<String>().having((s) => s.trim(), 'nonblank key', isNotEmpty),
    'type': type,
    'beaconId': id,
    'title': title,
    'occurredAt': endsWith('Z'),
    'authorId': author,
    'authorName': authorName,
    'authorImage': image,
  });
  expect(DateTime.parse(event.text('occurredAt')), instant.toUtc());
}

void _counts(
  _Json page, {
  required int total,
  required int open,
  Iterable<String> displayedUnread = const [],
}) {
  expect(page['totalUnread'], total);
  expect(page['openNew'], open);
  expect(page['unreadRequestIds'], unorderedEquals(displayedUnread));
}

_Json _result(_Json body, String field) {
  expect(body['errors'], isNull, reason: jsonEncode(body));
  final data = body['data']! as _Json;
  expect(data.keys, [field]);
  return data[field]! as _Json;
}

_Json _error(_Json body, String code) {
  final data = body['data'] as _Json?;
  expect(data?.values.nonNulls ?? const [], isEmpty, reason: jsonEncode(body));
  final errors = body['errors']! as List<Object?>;
  expect(errors, hasLength(1), reason: jsonEncode(body));
  final error = errors.single! as _Json;
  final extensions = error['extensions'] as _Json?;
  expect('${extensions?['code']}', code, reason: jsonEncode(body));
  return error;
}

Future<void> main() async {
  final f = FieldEventsPgFixture(); // Boots AccessJwtPgHarness and real PG.
  if (!await f.register('dashboard_graphql')) return;

  setUp(() async {
    // The shared fixture resets Requests, not viewer-owned dashboard state.
    await f.db.execute('''
TRUNCATE public.dashboard_activation, public.dashboard_event_snapshot,
         public.dashboard_read_operation, public.dashboard_event_read CASCADE
''');
    await activateDashboard(f);
  });

  Future<_Json> post(
    String query, {
    required String? bearer,
    _Json variables = const {},
    String? operationName,
  }) async {
    final response = await f.api.request(
      'POST',
      '/api/v2/graphql',
      bearer: bearer,
      body: jsonEncode({
        'query': query,
        'variables': variables,
        'operationName': ?operationName,
      }),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return jsonDecode(body) as _Json;
  }

  Future<_Json> snapshotBody({
    required String? bearer,
    List<String>? displayed,
    String? continuation,
  }) => post(
    _snapshotQuery,
    bearer: bearer,
    operationName: 'DashboardEvents',
    variables: {
      'displayedRequestIds': ?displayed,
      'continuation': ?continuation,
    },
  );

  Future<_Json> snapshot({
    String? token,
    List<String>? displayed,
    String? continuation,
  }) async {
    final body = await snapshotBody(
      bearer: token ?? f.jwt,
      displayed: displayed,
      continuation: continuation,
    );
    final page = _result(body, 'dashboardEvents');
    expect(
      page.keys,
      unorderedEquals([
        'events',
        'totalUnread',
        'openNew',
        'unreadRequestIds',
        'selection',
        'continuation',
      ]),
    );
    expect(
      page['selection'],
      isA<String>().having((s) => s.trim(), 'selection', isNotEmpty),
    );
    expect(page.keysOfEvents.toSet(), hasLength(page.events.length));
    // Results and participation are never served as Dashboard events.
    expect(
      page.events.map((e) => e['type']),
      everyElement(isIn(['newRequest', 'closure', 'enoughHelp'])),
    );
    return page;
  }

  Future<_Json> commandBody(
    String field,
    Map<String, String> args, {
    required String? bearer,
  }) {
    final names = _commandArgs[field]!;
    final variables = names.map((name) => '\$$name: String!').join(', ');
    final inputs = names.map((name) => '$name: \$$name').join(', ');
    final operation = '${field[0].toUpperCase()}${field.substring(1)}';
    return post(
      'mutation $operation($variables) { '
      '$field($inputs) { receipt revision } }',
      bearer: bearer,
      operationName: operation,
      variables: args,
    );
  }

  Future<_Json> command(
    String field,
    Map<String, String> args, {
    String? token,
  }) async {
    final result = _result(
      await commandBody(field, args, bearer: token ?? f.jwt),
      field,
    );
    expect(result, {
      'receipt': isA<String>().having((s) => s.trim(), 'receipt', isNotEmpty),
      'revision': isA<int>(),
    });
    return result;
  }

  Future<_Json> read(String key, String op, {String? token}) => command(
    _read,
    {'eventKey': key, 'operationId': op},
    token: token,
  );

  Future<List<String>> marks() async => [
    for (final row in await f.db.execute('''
SELECT to_jsonb(m)::text FROM public.dashboard_event_read m ORDER BY 1
'''))
      row.single! as String,
  ];

  /// Bulk insert real Requests, with a deterministic order and no ties.
  Future<List<String>> seedOpen(int count) async {
    await f.db.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, is_discoverable, published_at, created_at)
SELECT 'Bdash' || lpad(i::text, 8, '0'), '$fieldAuthor', 'Garden ' || i, '',
       0, true, now() - i * interval '1 minute', now() - i * interval '1 minute'
FROM generate_series(1, $count) AS i
''');
    return [for (var i = 1; i <= count; i++) _batchId(i)];
  }

  test(
    'the V2 schema exposes typed snapshots and only four viewer-bound commands',
    () async {
      final schema = _result(
        await post('''
      {
        __schema {
          queryType { fields { ...DashboardFieldSignature } }
          mutationType { fields(includeDeprecated: true) { ...DashboardFieldSignature } }
        }
      }
      fragment DashboardFieldSignature on __Field {
        name
        args {
          name
          type { kind name ofType { kind name ofType { kind name ofType { kind name } } } }
        }
        type { name ofType { name } }
      }
    ''', bearer: f.jwt),
        '__schema',
      );

      Map<String, _Json> fields(String root) => {
        for (final field
            in ((schema[root]! as _Json)['fields']! as List<Object?>)
                .cast<_Json>())
          field.text('name'): field,
      };
      final queries = fields('queryType');
      expect(queries.keys, contains('dashboardEvents'));
      expect(_arguments(queries['dashboardEvents']!), {
        'displayedRequestIds': '[String!]',
        'continuation': 'String',
      });
      final commands = fields('mutationType');
      expect(
        commands.keys.where((name) => name.startsWith('dashboard')),
        unorderedEquals(_commandArgs.keys),
      );
      for (final entry in _commandArgs.entries) {
        expect(_arguments(commands[entry.key]!), {
          for (final arg in entry.value) arg: 'String!',
        }, reason: entry.key);
      }

      Future<_Json> responseTypes(_Json field) async {
        final type = field['type']! as _Json;
        final name =
            (type['name'] ?? (type['ofType']! as _Json)['name'])! as String;
        final shape = _result(
          await post(
            r'''
        query DashboardResponseShape($name: String!) {
          __type(name: $name) {
            fields {
              name
              type { kind name ofType { kind name ofType { kind name ofType { kind name } } } }
            }
          }
        }
      ''',
            bearer: f.jwt,
            variables: {'name': name},
          ),
          '__type',
        );
        return {
          for (final item in (shape['fields']! as List<Object?>).cast<_Json>())
            item.text('name'): _type(item['type']! as _Json),
        };
      }

      final shape = await responseTypes(queries['dashboardEvents']!);
      expect(
        shape.keys,
        unorderedEquals([
          'events',
          'totalUnread',
          'openNew',
          'unreadRequestIds',
          'selection',
          'continuation',
        ]),
      );
      expect(shape['events'], allOf(startsWith('['), endsWith(']!')));
      final landedShape = await responseTypes(
        queries['constellationFieldEvents']!,
      );
      String elementType(Object? type) =>
          (type! as String).replaceAll(RegExp(r'[\[\]!]'), '');
      expect(elementType(shape['events']), elementType(landedShape['events']));
      expect(shape['totalUnread'], 'Int!');
      expect(shape['openNew'], 'Int!');
      expect(shape['unreadRequestIds'], anyOf('[String]!', '[String!]!'));
      expect(shape['selection'], 'String!');
      expect(shape['continuation'], 'String');
      for (final field in _commandArgs.keys) {
        expect(await responseTypes(commands[field]!), {
          'receipt': 'String!',
          'revision': 'Int!',
        }, reason: field);
      }
    },
  );

  test(
    'old open Requests and recent transitions have exact event fields and UTC instants',
    () async {
      // Include sub-millisecond precision and a non-UTC offset in the write.
      final publication =
          (await f.db.execute(
                "SELECT date_trunc('second', now()) - interval '400 days' + interval '1234 microseconds'",
              )).single.single!
              as DateTime;
      final offsetTime = publication
          .toUtc()
          .add(const Duration(hours: 5, minutes: 30))
          .toIso8601String()
          .replaceFirst('Z', '+05:30');
      await f.beacon(_a, publicationTime: "'$offsetTime'::timestamptz");
      await f.beacon(_b, status: 6, forwarded: true);
      await f.beacon(
        _c,
        status: 8,
        author: fieldOther,
        title: 'Ремонт',
        forwarded: true,
      );
      final closure = await f.log(_b, to: 6);
      final enough = await f.log(_c, at: "now() - interval '1 hour'");
      final page = await snapshot(displayed: [_a, _b]);
      _counts(page, total: 3, open: 1, displayedUnread: [_a]);
      expect(page['continuation'], isNull);
      expect(page.events, hasLength(3));
      _event(page.events[0], id: _a, type: 'newRequest', instant: publication);
      _event(page.events[1], id: _b, type: 'closure', instant: closure);
      _event(
        page.events[2],
        id: _c,
        type: 'enoughHelp',
        instant: enough,
        title: 'Ремонт',
        author: fieldOther,
        authorName: 'Мария 1',
        image: null,
      );

      await f.db.execute(
        "UPDATE public.beacon SET status = 8 WHERE id = '$_a'",
      );
      final at = await f.log(_a);
      final changed = await snapshot(displayed: [_a, _b]);
      _counts(changed, total: 3, open: 0);
      expect(changed.keysOfEvents, isNot(contains(page.events.first['key'])));
      _event(
        changed.events.singleWhere((e) => e['beaconId'] == _a),
        id: _a,
        type: 'enoughHelp',
        instant: at,
      );
    },
  );

  test(
    'only transitions use the first-login window and only joinable Requests are new',
    () async {
      final login = await activateDashboard(f, daysAgo: 14);
      final bounds = login.subtract(const Duration(days: 7));
      await f.beacon(_a, status: 7, publicationTime: _old);
      await f.beacon(_b, author: fieldViewer, publicationTime: _old);
      await f.beacon(_c, author: fieldOther, publicationTime: _old);
      await f.pin(_c); // A candidate, not an access grant.
      expect(await f.readable(_c), isFalse);
      const offered = 'Bdashoffered1';
      const accepted = 'Bdashaccept01';
      // A pending offer already prevents a second offer, so both Requests
      // are non-joinable for this viewer, even before an author accepts.
      for (final id in [offered, accepted]) {
        await f.beacon(id, forwarded: true, publicationTime: _old);
        await getIt<HelpOfferCase>().offerHelp(
          beaconId: id,
          userId: fieldViewer,
        );
      }
      await getIt<CoordinationCase>().acceptHelpOffer(
        beaconId: accepted,
        offerUserId: fieldViewer,
        actorUserId: fieldAuthor,
      );
      final expected = <(String, String)>[(_a, 'newRequest')];
      for (final (status, type) in [(6, 'closure'), (8, 'enoughHelp')]) {
        // Just outside and inside the window, and one day after first login.
        for (final (index, hour) in [-1, 1, 8 * 24].indexed) {
          final id = 'Bwindow$status$index';
          await f.beacon(id, status: status, forwarded: true);
          final instant = bounds.add(Duration(hours: hour));
          await f.log(
            id,
            to: status,
            at: "'${instant.toIso8601String()}'::timestamptz",
          );
          if (hour > 0) expected.add((id, type));
        }
      }
      final page = await snapshot(displayed: [_a, _b, _c, offered, accepted]);
      _counts(page, total: 5, open: 1, displayedUnread: [_a]);
      expect(
        page.events.map((e) => (e['beaconId'], e['type'])),
        unorderedEquals(expected),
      );
    },
  );

  test(
    'a continuation returns the remaining event without changing the selection or counts',
    () async {
      final ids = await seedOpen(151);
      final first = await snapshot(displayed: [ids.last]);
      _counts(first, total: 151, open: 151, displayedUnread: [ids.last]);
      expect(first.events, hasLength(150));
      expect(
        first['continuation'],
        isA<String>().having((s) => s.trim(), 'cursor', isNotEmpty),
      );
      final last = await snapshot(
        continuation: first.text('continuation'),
        displayed: [ids.last],
      );
      _counts(last, total: 151, open: 151, displayedUnread: [ids.last]);
      expect(last['selection'], first['selection']);
      expect(last['continuation'], isNull);
      expect(last.events, hasLength(1));
      expect(
        last.keysOfEvents.toSet().intersection(first.keysOfEvents.toSet()),
        isEmpty,
      );
      expect(
        [...first.events, ...last.events].map((e) => e['beaconId']),
        unorderedEquals(ids),
      );
    },
  );

  test(
    'opening a Request marks only its selected events and retries return the first result',
    () async {
      await f.beacon(_a, publicationTime: _old);
      await f.beacon(_b, publicationTime: _old);
      await f.log(_a, at: "now() - interval '1 hour'");
      final before = await snapshot(displayed: [_a, _b]);
      _counts(before, total: 3, open: 2, displayedUnread: [_a, _b]);
      expect(before.events.where((e) => e['beaconId'] == _a), hasLength(2));
      final otherKey = before.events
          .singleWhere((e) => e['beaconId'] == _b)
          .text('key');
      final revisionBefore =
          (await read(_unknownKey, 'baseline'))['revision']! as int;
      final args = {
        'beaconId': _a,
        'selection': before.text('selection'),
        'operationId': 'open-a',
      };
      // This transition also belongs to A, but is not in the selection.
      final newTransitionAt = await f.log(_a, to: 6);
      final withArrival = await snapshot();
      _counts(withArrival, total: 4, open: 2);
      final arrival = withArrival.events.singleWhere(
        (e) => e['type'] == 'closure',
      );
      _event(arrival, id: _a, type: 'closure', instant: newTransitionAt);
      final arrivalKey = arrival.text('key');
      final opened = await command(_open, args);
      expect(opened['revision'], revisionBefore + 1);
      final after = await snapshot(displayed: [_a, _b]);
      _counts(after, total: 2, open: 1, displayedUnread: [_b]);
      expect(after.keysOfEvents, unorderedEquals([otherKey, arrivalKey]));
      expect(await command(_open, args), opened);
      expect(
        (await snapshot()).keysOfEvents,
        unorderedEquals([otherKey, arrivalKey]),
      );
      final restored = await command(_undo, {
        'receipt': opened.text('receipt'),
        'operationId': 'undo-open',
      });
      expect(restored['revision'], (opened['revision']! as int) + 1);
      expect(await command(_open, args), opened);
      expect(
        (await snapshot()).keysOfEvents,
        unorderedEquals([...before.keysOfEvents, arrivalKey]),
      );
    },
  );

  test(
    'marking all uses the selected events and leaves a later publication unread',
    () async {
      await f.beacon(_a, publicationTime: _old);
      await f.beacon(_b, publicationTime: _old);
      final before = await snapshot();
      _counts(before, total: 2, open: 2);
      expect(
        before.events.map((e) => e['beaconId']),
        unorderedEquals([_a, _b]),
      );
      final revisionBefore =
          (await read(_unknownKey, 'baseline'))['revision']! as int;
      await f.beacon(_c, status: 3, published: false);
      await getIt<BeaconCase>().publishDraft(userId: fieldAuthor, beaconId: _c);
      final args = {
        'selection': before.text('selection'),
        'operationId': 'read-all',
      };
      final marked = await command(_all, args);
      expect(marked['revision'], revisionBefore + 1);
      expect(await command(_all, args), marked);
      final after = await snapshot(displayed: [_a, _b, _c]);
      _counts(after, total: 1, open: 1, displayedUnread: [_c]);
      expect(after.events.single, containsPair('beaconId', _c));
      await read(after.keysOfEvents.single, 'read-arrival');
      expect(await command(_all, args), marked);
    },
  );

  test(
    'a read syncs to another session of the same account but not to another viewer',
    () async {
      await f.beacon(_a, publicationTime: _old);
      await f.forward(_a, fieldAuthor, fieldStranger);
      final second = (await f.api.issue()).jwt;
      final other = await f.strangerJwt();
      expect(second, isNot(f.jwt));
      final key = (await snapshot()).keysOfEvents.single;
      expect((await snapshot(token: second)).keysOfEvents, [key]);
      expect((await snapshot(token: other)).keysOfEvents, [key]);
      final revisionBefore =
          (await read(_unknownKey, 'baseline'))['revision']! as int;
      final marked = await read(key, 'read-a');
      expect(marked['revision'], revisionBefore + 1);
      expect(await read(key, 'read-a'), marked);
      final sameAccount = await snapshot(token: second, displayed: [_a]);
      _counts(sameAccount, total: 0, open: 0);
      expect(sameAccount.events, isEmpty);
      final otherAccount = await snapshot(token: other, displayed: [_a]);
      _counts(otherAccount, total: 1, open: 1, displayedUnread: [_a]);
      expect(otherAccount.keysOfEvents, [key]);
      expect(await read(key, 'read-a', token: second), marked);
    },
  );

  test(
    'undo restores the read event once, unless a second session also read it',
    () async {
      await f.beacon(_a);
      final second = (await f.api.issue()).jwt;
      final key = (await snapshot()).keysOfEvents.single;
      final marked = await read(key, 'first-read');
      expect((await snapshot()).events, isEmpty);
      final undoArgs = {
        'receipt': marked.text('receipt'),
        'operationId': 'first-undo',
      };
      final undone = await command(_undo, undoArgs);
      expect(undone['revision'], (marked['revision']! as int) + 1);
      expect(await command(_undo, undoArgs, token: second), undone);
      expect((await snapshot()).keysOfEvents, [key]);

      final older = await read(key, 'new-read');
      expect(older['revision'], (undone['revision']! as int) + 1);
      final newer = await read(key, 'second-session-read', token: second);
      expect(newer['revision'], older['revision']);
      final protected = await command(_undo, {
        'receipt': older.text('receipt'),
        'operationId': 'protected-undo',
      });
      expect(protected['revision'], older['revision']);
      expect((await snapshot()).events, isEmpty);
      expect(await read(key, 'first-read', token: second), marked);
      expect(await command(_undo, undoArgs), undone);
      final page = await snapshot(token: second, displayed: [_a]);
      _counts(page, total: 0, open: 0);
      expect(page.events, isEmpty);
    },
  );

  test(
    'all five Dashboard fields reject anonymous calls without changing marks',
    () async {
      // Fail on the anonymous query even before the signed setup needs the new API.
      final anonymous = await snapshotBody(bearer: null);
      _error(anonymous, '1102');
      expect(anonymous['data'], isNull);
      expect(await marks(), isEmpty);
      await f.beacon(_a);
      await f.beacon(_b);
      final page = await snapshot();
      final key = page.events
          .singleWhere((e) => e['beaconId'] == _a)
          .text('key');
      final otherKey = page.events
          .singleWhere((e) => e['beaconId'] == _b)
          .text('key');
      final receipt = (await read(otherKey, 'signed-read')).text('receipt');
      final before = await marks();
      expect(before, hasLength(1));
      for (final (field, args) in <(String, Map<String, String>)>[
        (_read, {'eventKey': key}),
        (_open, {'beaconId': _a, 'selection': page.text('selection')}),
        (_all, {'selection': page.text('selection')}),
        (_undo, {'receipt': receipt}),
      ]) {
        final body = await commandBody(field, {
          ...args,
          'operationId': 'anonymous-$field',
        }, bearer: null);
        _error(body, '1102');
        expect(body['data'], isNull, reason: field);
        expect(await marks(), before, reason: field);
      }
      expect((await snapshot()).keysOfEvents, [key]);
    },
  );

  test(
    'unknown, foreign or expired selections, continuations and undo receipts do not disclose Requests',
    () async {
      final batch = await seedOpen(151);
      // One Request per temporary peer enters the Field through forwards.
      // Give W two different authors so both Requests are eligible.
      await f.beacon(
        _a,
        author: fieldOther,
        title: 'Private snapshot Request',
        publicationTime: 'now()', // Keep the receipt target on the first page.
        forwarded: true,
      );
      await f.forward(_a, fieldOther, fieldStranger);
      await f.forward(batch.first, fieldAuthor, fieldStranger);
      final other = await f.strangerJwt();
      final sharedPage = await snapshot(token: other);
      expect(
        sharedPage.events.map((e) => e['beaconId']),
        unorderedEquals([_a, batch.first]),
      );
      final key = sharedPage.events
          .singleWhere((e) => e['beaconId'] == _a)
          .text('key');
      final receiptSnapshot = await snapshot();
      final receiptSelection = receiptSnapshot.text('selection');
      expect(receiptSnapshot.keysOfEvents, contains(key));
      final receipt = (await command(_open, {
        'beaconId': _a,
        'selection': receiptSelection,
        'operationId': 'owner-open',
      })).text('receipt');
      await read(key, 'other-read', token: other);
      final before = await marks();
      expect(before, hasLength(2));
      final first = await snapshot();
      final cursor = first.text('continuation');
      final selection = first.text('selection');
      expect(selection, isNot(receiptSelection));
      final liveTail = await snapshot(continuation: cursor);
      expect(liveTail.events.single['beaconId'], batch.last);

      const missing = 'ffffffff-ffff-4fff-8fff-ffffffffffff';
      _Json? referenceError;
      var operation = 0;
      Future<void> check(Future<_Json> response) async {
        final body = await response;
        final error = _error(body, '1002');
        // GraphQL may attach operation-specific locations/paths. The application
        // error, including its message and extensions, must not distinguish these cases.
        final applicationError = {...error}
          ..remove('locations')
          ..remove('path');
        referenceError ??= applicationError;
        expect(applicationError, referenceError);
        for (final secret in [
          _a,
          ...batch,
          key,
          ...first.keysOfEvents,
          ...liveTail.keysOfEvents,
        ]) {
          expect(jsonEncode(body), isNot(contains(secret)));
        }
        expect(await marks(), before);
      }

      Future<void> snapshotRefs(
        String cursor,
        String selected,
        String token,
      ) async {
        await check(snapshotBody(bearer: token, continuation: cursor));
        await check(
          commandBody(_open, {
            'beaconId': batch.first,
            'selection': selected,
            'operationId': 'ref-${operation++}',
          }, bearer: token),
        );
        await check(
          commandBody(_all, {
            'selection': selected,
            'operationId': 'ref-${operation++}',
          }, bearer: token),
        );
      }

      await snapshotRefs(missing, missing, f.jwt);
      await snapshotRefs(cursor, selection, other);
      await check(
        commandBody(_undo, {
          'receipt': missing,
          'operationId': 'unknown-undo',
        }, bearer: f.jwt),
      );
      await check(
        commandBody(_undo, {
          'receipt': receipt,
          'operationId': 'foreign-undo',
        }, bearer: other),
      );

      // Migration 0438 stores the lifetime on the snapshot; continuations
      // point to items in that snapshot. Age each capture without deleting it
      // or dropping the operation that produced the undo receipt.
      Future<void> expireSnapshot(String token) async {
        final aged = await f.db.execute(
          Sql.named('''
UPDATE public.dashboard_event_snapshot
SET expires_at = expires_at - interval '31 minutes'
WHERE viewer_id = @viewer AND selection = @selection
RETURNING selection
'''),
          parameters: {'viewer': fieldViewer, 'selection': token},
        );
        expect(aged.map((row) => row.single), [token]);
      }

      await expireSnapshot(receiptSelection);
      await check(
        commandBody(_undo, {
          'receipt': receipt,
          'operationId': 'expired-undo',
        }, bearer: f.jwt),
      );
      // The cursor is still live while only the receipt's snapshot has aged.
      expect(await snapshot(continuation: cursor), liveTail);
      await expireSnapshot(selection);
      await snapshotRefs(cursor, selection, f.jwt);
    },
  );

  test(
    'revocation removes an unloaded event and its badge from both fresh and continued reads',
    () async {
      const title = 'Only invitees may see this greenhouse';
      await f.beacon(
        _a,
        author: fieldOther,
        title: title,
        publicationTime: _old,
        forwarded: true,
      );
      expect(await f.readable(_a), isTrue);
      final revokedKey = (await snapshot()).keysOfEvents.single;
      final ids = await seedOpen(151);
      final first = await snapshot(displayed: [_a]);
      _counts(first, total: 152, open: 152, displayedUnread: [_a]);
      expect(first.events, hasLength(150));
      expect(first.keysOfEvents, isNot(contains(revokedKey)));
      final cursor = first.text('continuation');
      final visibleTail = await snapshot(continuation: cursor, displayed: [_a]);
      expect(
        visibleTail.events.map((e) => e['beaconId']),
        unorderedEquals([ids.last, _a]),
      );
      final baseline = await read(_unknownKey, 'before-revocation');
      await f.db.execute('''
UPDATE public.beacon_forward_edge SET cancelled_at = now()
WHERE beacon_id = '$_a' AND recipient_id = '$fieldViewer'
''');
      expect(await f.readable(_a), isFalse);

      for (final continuation in [cursor, null]) {
        final body = await snapshotBody(
          bearer: f.jwt,
          continuation: continuation,
          displayed: [_a, ids.last],
        );
        for (final secret in [_a, title, revokedKey]) {
          expect(jsonEncode(body), isNot(contains(secret)));
        }
        final page = _result(body, 'dashboardEvents');
        _counts(page, total: 151, open: 151, displayedUnread: [ids.last]);
        if (continuation == null) {
          expect(
            page.events.map((e) => e['beaconId']),
            unorderedEquals(ids.take(150)),
          );
        } else {
          expect(page.events.single['beaconId'], ids.last);
          expect(page['selection'], first['selection']);
          expect(page['continuation'], isNull);
        }
      }
      final revoked = await read(revokedKey, 'revoked-read');
      final unknown = await read(_unknownKey, 'unknown-read');
      expect(revoked['revision'], unknown['revision']);
      expect(revoked['revision'], baseline['revision']);
      expect(await marks(), isEmpty);
    },
  );

  test(
    'all Dashboard fields reject blank or oversized input without changing marks',
    () async {
      final ids = await seedOpen(151);
      await f.beacon(_a);
      final accepted = await snapshot(displayed: ids.take(150).toList());
      _counts(accepted, total: 152, open: 152, displayedUnread: ids.take(150));
      final before = await marks();
      _error(await snapshotBody(bearer: f.jwt, displayed: ids), '1001');
      expect(await marks(), before);

      final key = accepted.keysOfEvents.first;
      final receipt = (await read(key, 'x' * 1024)).text('receipt');
      final baseline = await marks();
      expect(baseline, hasLength(1));
      final invalid = ['', ' \t ', 'x' * 1025];
      for (final value in invalid) {
        _error(await snapshotBody(bearer: f.jwt, continuation: value), '1001');
        expect(await marks(), baseline);
      }
      var operation = 0;
      for (final (field, args) in <(String, Map<String, String>)>[
        (_read, {'eventKey': accepted.keysOfEvents.elementAt(1)}),
        (_open, {'beaconId': ids[1], 'selection': accepted.text('selection')}),
        (_all, {'selection': accepted.text('selection')}),
        (_undo, {'receipt': receipt}),
      ]) {
        for (final arg in _commandArgs[field]!) {
          for (final value in invalid) {
            final body = await commandBody(field, {
              ...args,
              'operationId': 'invalid-${operation++}',
              arg: value,
            }, bearer: f.jwt);
            _error(body, '1001');
            expect(await marks(), baseline, reason: '$field/$arg');
          }
        }
      }
    },
  );

  test(
    'the original Field events document still returns both transitions after Dashboard reads',
    () async {
      await f.beacon(_b, status: 6, forwarded: true);
      await f.beacon(
        _c,
        status: 8,
        author: fieldOther,
        title: 'Ремонт',
        forwarded: true,
      );
      final closure = await f.log(_b, to: 6);
      final enough = await f.log(_c, at: "now() - interval '1 hour'");
      Future<_Json> legacy() async => _result(
        await post(
          _legacyQuery,
          bearer: f.jwt,
          operationName: 'ConstellationFieldEventsFetch',
        ),
        'constellationFieldEvents',
      );
      final before = await legacy();
      expect(before.keys, unorderedEquals(['capped', 'events']));
      expect(before['capped'], isFalse);
      expect(before.events, hasLength(2));
      _event(
        before.events[0],
        id: _b,
        type: 'closure',
        instant: closure,
        image: {...fieldAvatar, 'created_at': isA<String>()},
      );
      _event(
        before.events[1],
        id: _c,
        type: 'enoughHelp',
        instant: enough,
        title: 'Ремонт',
        author: fieldOther,
        authorName: 'Мария 1',
        image: null,
      );
      final page = await snapshot();
      _counts(page, total: 2, open: 0);
      await command(_all, {
        'selection': page.text('selection'),
        'operationId': 'mark-legacy-transitions',
      });
      expect((await snapshot()).events, isEmpty);
      expect(await legacy(), before);
    },
  );
}
