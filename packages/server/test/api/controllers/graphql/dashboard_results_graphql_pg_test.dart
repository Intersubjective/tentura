@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../../../support/dashboard_event_source_pg_fixture.dart'
    show activateDashboard;
import '../../../support/dashboard_results_pg_fixture.dart';
import '../../../support/field_events_pg_fixture.dart';

const _signature = '''
fragment ResultField on __Field {
  name
  args { name type { ...ResultType } }
  type { ...ResultType }
}
fragment ResultType on __Type {
  kind name ofType { kind name ofType { kind name ofType { kind name } } }
}
''';

String _type(Json field) {
  String render(Json type) => switch (type['kind']) {
    'NON_NULL' => '${render(type['ofType']! as Json)}!',
    'LIST' => '[${render(type['ofType']! as Json)}]',
    _ => type['name']! as String,
  };
  return render(field['type']! as Json);
}

Map<String, Json> _fields(Json type) => {
  for (final field in type.rows('fields')) field['name']! as String: field,
};

void _error(Json body, String code) {
  final data = body['data'] as Json?;
  expect(data?.values.nonNulls ?? const [], isEmpty, reason: jsonEncode(body));
  final errors = body.rows('errors');
  expect(errors, hasLength(1));
  final extensions = errors.single['extensions'] as Json?;
  expect('${extensions?['code']}', code, reason: jsonEncode(body));
}

void _noIdentity(Json body, Iterable<int> numbers) {
  final text = jsonEncode(body);
  for (final n in numbers) {
    expect(text, isNot(contains(personId(n))));
    expect(text, isNot(contains(person(n)['displayName']! as String)));
  }
}

DateTime _instant(Json row) {
  expect(row['closedAt'], endsWith('Z'));
  return DateTime.parse(row['closedAt']! as String);
}

Future<void> main() async {
  final f = DashboardResultsFixture();
  if (!await f.register('results_wire')) return;
  final field = f.field;
  final a = resultId(1);
  final b = resultId(2);
  final c = resultId(3);

  test(
    'the two results queries expose only viewer-bound summaries and opaque cursors',
    () async {
      final schema = (await f.post('''
{ __schema { queryType { fields(includeDeprecated: true) { ...ResultField } } } }
$_signature
''', bearer: f.jwt)).data('__schema');
      final queries = _fields(schema['queryType']! as Json);
      expect(
        queries.keys,
        containsAll(['dashboardResults', 'dashboardResultHelpers']),
      );
      final results = queries['dashboardResults']!;
      final helpers = queries['dashboardResultHelpers']!;
      Map<String, String> args(Json field) => {
        for (final arg in field.rows('args'))
          arg['name']! as String: _type(arg),
      };
      expect(args(results), {'limit': 'Int', 'continuation': 'String'});
      expect(args(helpers), {'beaconId': 'String!', 'continuation': 'String!'});

      Future<Map<String, Json>> shape(Json field, List<String> names) async {
        final name = _type(field).replaceAll(RegExp(r'[\[\]!]'), '');
        final body = await f.post('''
{ __type(name: "$name") { fields(includeDeprecated: true) { ...ResultField } } }
$_signature
''', bearer: f.jwt);
        final fields = _fields(body.data('__type'));
        expect(fields.keys, unorderedEquals(names), reason: name);
        for (final item in fields.values) {
          expect(
            args(item).keys,
            isNot(contains(matches(RegExp('viewer', caseSensitive: false)))),
          );
        }
        if (fields['continuation'] case final cursor?) {
          expect(_type(cursor), 'String');
        }
        return fields;
      }

      final page = await shape(results, ['results', 'continuation']);
      final row = await shape(page['results']!, [
        'beaconId',
        'title',
        'closedAt',
        'authorId',
        'authorName',
        'authorImage',
        'helpers',
      ]);
      expect(_type(row['authorImage']!), isNot(endsWith('!')));
      final embedded = await shape(row['helpers']!, [
        'total',
        'people',
        'continuation',
      ]);
      final more = await shape(helpers, ['people', 'continuation']);
      for (final roster in [embedded, more]) {
        await shape(roster['people']!, ['id', 'displayName', 'avatarImageId']);
      }
    },
  );

  test(
    'a two-result JWT preview returns stored titles, UTC instants and nullable author photos for both readers',
    () async {
      const title = 'Окно — «Б» 🌱';
      final older = await f.seed(
        a,
        helpers: [personId(1)],
        at: "now() - interval '3 days'",
      );
      final newer = await f.seed(
        b,
        helpers: [personId(2)],
        author: fieldOther,
        at: "now() - interval '2 days'",
      );
      final newest = await f.seed(
        c,
        helpers: [personId(3)],
        title: title,
        at: "date_trunc('second', now()) - interval '1 day' + interval '123456 microseconds'",
      );
      for (final id in [a, b, c]) {
        await field.forward(
          id,
          id == b ? fieldOther : fieldAuthor,
          fieldStranger,
        );
      }
      for (final token in [f.jwt, await field.strangerJwt()]) {
        final page = await f.page(bearer: token, limit: 2);
        expect(page.keys, unorderedEquals(['results', 'continuation']));
        expect(page.ids, [c, b]);
        for (final (row, id, instant, helper) in [
          (page.results.first, c, newest, 3),
          (page.results.last, b, newer, 2),
        ]) {
          expect(row, {
            'beaconId': id,
            'title': id == c ? title : fieldTitle,
            'closedAt': endsWith('Z'),
            'authorId': id == c ? fieldAuthor : fieldOther,
            'authorName': id == c ? 'Анна' : 'Мария 1',
            'authorImage': id == c ? fieldAvatar : null,
            'helpers': {
              'total': 1,
              'people': [person(helper)],
              'continuation': null,
            },
          });
          expect(_instant(row), instant);
        }
        final end = await f.page(bearer: token, limit: 2, after: page.next);
        expect(end.ids, [a]);
        expect(_instant(end.results.single), older);
        expect(end['continuation'], isNull);
      }
    },
  );

  Future<String> startRoster(int count) async {
    await f.seed(a, helpers: [for (var n = count; n >= 1; n--) personId(n)]);
    final result = (await f.page()).results.single;
    expect(result['beaconId'], a);
    final helpers = result.helpers;
    expect(helpers['total'], count);
    expect(helpers['people'], [person(1), person(2), person(3)]);
    return helpers.next;
  }

  for (final (name, query) in [
    ('dashboardResults', resultsQuery),
    ('dashboardResultHelpers', resultHelpersQuery),
  ]) {
    test('anonymous $name reads return 1102 without data', () async {
      final body = await f.post(
        query,
        bearer: null,
        variables: query == resultsQuery
            ? {'limit': 2}
            : {'beaconId': a, 'continuation': await startRoster(7)},
      );
      _error(body, '1102');
      if (query == resultsQuery) expect(body['data'], isNull);
    });
  }

  test(
    'direct close and review finalization use the closure event instant, not the review opening',
    () async {
      await activateDashboard(field);
      await field.beacon(a, forwarded: true);
      await f.admit(a, [personId(1)]);
      await f.close(a, confirmed: true);
      expect(await f.stack.closures.latestEpoch(a), isNull);
      await f.openReview(b);
      final opened = (await f.stack.closures.liveEpoch(b))!.openedAt;
      await f.finalize(b);
      final closures = await f.closureEvents();
      expect(closures.map((e) => e['beaconId']), unorderedEquals([a, b]));
      final page = await f.page();
      expect(page.ids, [b, a]);
      for (final row in page.results) {
        final event = closures.singleWhere(
          (e) => e['beaconId'] == row['beaconId'],
        );
        expect(_instant(row), DateTime.parse(event['occurredAt']! as String));
      }
      expect(_instant(page.results.first).isAfter(opened), isTrue);
    },
  );

  test(
    'each JWT filters blocked and blank identities before counting and paging accepted people',
    () async {
      await field.beacon(a, forwarded: true);
      await field.forward(a, fieldAuthor, fieldStranger);
      await f.offer(a, personId(6), 'pending');
      await f.offer(a, personId(7), 'declined');
      await f.admit(a, [for (var n = 5; n > 0; n--) personId(n)]);
      await f.close(a, confirmed: true);
      expect((await f.stack.confirmation(a)).published, isTrue);
      const photo = 'd83da0c0-e02b-4333-a123-d1a000000002';
      await f.sql('''
INSERT INTO public.image (id, author_id, hash, width, height)
VALUES ('$photo', '${personId(4)}', 'helper', 32, 32)
''');
      await f.sql(
        '''UPDATE public."user" SET image_id = '$photo' WHERE id = '${personId(4)}' ''',
      );
      await f.sql(
        '''UPDATE public."user" SET display_name = E' \\t\\n ' WHERE id = '${personId(3)}' ''',
      );
      addTearDown(() async {
        await f.sql(
          '''UPDATE public."user" SET image_id = NULL WHERE id = '${personId(4)}' ''',
        );
        await f.sql('''DELETE FROM public.image WHERE id = '$photo' ''');
        await f.sql(
          '''UPDATE public."user" SET display_name = 'Helper #3.' WHERE id = '${personId(3)}' ''',
        );
      });
      await field.block(fieldViewer, personId(1));
      await field.block(personId(2), fieldViewer);
      final fourth = {...person(4), 'avatarImageId': photo};
      final first = await f.post(
        resultsQuery,
        bearer: f.jwt,
        variables: {'limit': 2},
      );
      final restricted = first.data('dashboardResults');
      expect(restricted.ids, [a]);
      expect(restricted.results.single.helpers, {
        'total': 2,
        'people': [fourth, person(5)],
        'continuation': null,
      });
      _noIdentity(first, [1, 2, 3, 6, 7]);
      final token = await field.strangerJwt();
      final second = await f.post(
        resultsQuery,
        bearer: token,
        variables: {'limit': 2},
      );
      final visible = second.data('dashboardResults');
      expect(visible.ids, [a]);
      final helpers = visible.results.single.helpers;
      expect(helpers['total'], 4);
      expect(helpers['people'], [person(1), person(2), fourth]);
      _noIdentity(second, [3, 6, 7]);
      final remaining = await f.roster(a, helpers.next, bearer: token);
      final last = remaining.data('dashboardResultHelpers');
      expect(last['people'], [person(5)]);
      expect(last['continuation'], isNull);
      _noIdentity(remaining, [3, 6, 7]);
    },
  );

  Future<void> finishRoster(
    String firstCursor,
    List<int> remaining, {
    int? blocked,
  }) async {
    var cursor = firstCursor;
    final expected = remaining.map(person).toList();
    final seen = <Json>[];
    while (true) {
      final body = await f.roster(a, cursor);
      final page = body.data('dashboardResultHelpers');
      if (blocked != null) _noIdentity(body, [blocked]);
      final people = page.rows('people');
      expect(people.length, inInclusiveRange(1, 50));
      seen.addAll(people);
      expect(seen, expected.take(seen.length).toList());
      if (page['continuation'] == null) break;
      cursor = page.next;
    }
    expect(seen, expected);
  }

  test(
    'three embedded helpers and four continued helpers cover a seven-person roster once in ID order',
    () async {
      await finishRoster(await startRoster(7), [4, 5, 6, 7]);
    },
  );

  test(
    'a helper blocking the viewer after preview disappears from continuation',
    () async {
      final cursor = await startRoster(7);
      await field.block(personId(5), fieldViewer);
      await finishRoster(cursor, [4, 6, 7], blocked: 5);
    },
  );

  for (final (label, revoked) in [('a revoked', true), ('an unknown', false)]) {
    test(
      '$label Request returns 1002 without exposing any roster data',
      () async {
        // Each case gets its own fresh cursor from a readable Request. In
        // the unknown case the source remains readable throughout the call.
        final unknown = resultId(99);
        if (!revoked) {
          expect(
            await field.db.execute(
              "SELECT id FROM public.beacon WHERE id = '$unknown'",
            ),
            isEmpty,
          );
        }
        final cursor = await startRoster(7);
        if (revoked) await f.revoke(a);
        final body = await f.roster(revoked ? a : unknown, cursor);
        _error(body, '1002');
        _noIdentity(body, [1, 2, 3, 4, 5, 6, 7]);
        expect(jsonEncode(body), isNot(contains('"total"')));
        expect(jsonEncode(body), isNot(contains('"people"')));
      },
    );
  }

  test('helper continuations return at most fifty people per page', () async {
    await finishRoster(await startRoster(57), [
      for (var i = 4; i <= 57; i++) i,
    ]);
  });

  test(
    'omitting limit returns twenty results and a limit of one returns just one',
    () async {
      final ids = List.generate(21, resultId);
      for (final id in ids) {
        await f.seed(id, at: "'2026-01-03T08:15:12Z'::timestamptz");
      }
      final page = await f.page();
      expect(page.ids, ids.take(20));
      final last = await f.page(after: page.next);
      expect(last.ids, [ids.last]);
      expect(last['continuation'], isNull);
      final one = await f.page(limit: 1);
      expect(one.ids, [ids.first]);
      expect(one['continuation'], isNotNull);
    },
  );

  for (final limit in [0, 51]) {
    test('a limit of $limit returns 1001 and no results', () async {
      _error(
        await f.post(resultsQuery, bearer: f.jwt, variables: {'limit': limit}),
        '1001',
      );
    });
  }
  for (final (label, cursor) in [
    ('empty', ''),
    ('blank', '   '),
    ('malformed', '%not-a-cursor!'),
    ('1025-character', 'x' * 1025),
  ]) {
    for (final fieldName in ['dashboardResults', 'dashboardResultHelpers']) {
      test(
        '$fieldName rejects a $label continuation with 1001 and no data',
        () async {
          await f.seed(a);
          final body = fieldName == 'dashboardResults'
              ? await f.post(
                  resultsQuery,
                  bearer: f.jwt,
                  variables: {'continuation': cursor},
                )
              : await f.roster(a, cursor);
          _error(body, '1001');
        },
      );
    }
  }
}
