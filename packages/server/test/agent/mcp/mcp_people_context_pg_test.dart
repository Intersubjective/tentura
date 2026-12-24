@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/main_db_pool.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/domain/capability/capability_evidence_models.dart';
import 'package:tentura_server/domain/port/witness_window_port.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/query_counter.dart';
import 'mcp_knowledge_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

const _tool = 'tentura_people_context';

Future<void> main() async {
  await McpPgFixture.register('people_context', (fixture) {
    group('Batch people context', () {
      late McpPgFixture harness;
      late PeopleReadPgFixture data;
      late String viewer;
      late String token;

      setUp(() async {
        harness = fixture();
        data = PeopleReadPgFixture(harness);
        viewer = await data.createUser('Garden organizer');
      });

      Future<http.Response> call(List<String> ids) =>
          callPeopleReadTool(harness, token, _tool, {'person_ids': ids});

      Future<List<JsonObject>> items(List<String> ids) async =>
          jsonRows(readToolOutput(await call(ids))['items']);

      Future<JsonObject> dossier(String person) async => readToolOutput(
        await callPeopleReadTool(harness, token, personGetTool, {
          'person_id': person,
        }),
      );

      Future<void> join(String request, String person) => harness.oauth.query(
        'INSERT INTO public.beacon_participant '
        '(beacon_id, user_id, role, status, room_access) '
        'VALUES (@request, @person, 2, 0, 3)',
        {'request': request, 'person': person},
      );

      test(
        'returns one item per person in request order with the same help tags '
        'and shared Requests as the person dossier',
        () async {
          final witness = await data.createUser('Garden witness');
          final people = [
            for (final name in ['Anna K.', 'Boris L.', 'Clara M.'])
              await data.createUser(name),
          ];
          for (final person in people) {
            await data.voteFor(viewer, person);
          }
          await _seedHelpEvidence(harness, viewer, people[0], witness);
          await _cacheVisibility(harness, viewer, people[0]);
          final request = await data.createRequest(viewer, 'Plant new trees');
          await join(request, people[1]);
          await join(request, people[2]);
          token = await data.token(viewer);

          // Not sorted by ID, so request order is observable.
          final asked = [...people]..sort((a, b) => b.compareTo(a));
          final listed = await items(asked);
          expect(listed.map((item) => item['id']), orderedEquals(asked));
          var withHelpTags = 0;
          for (final item in listed) {
            final id = item['id']! as String;
            final person = await dossier(id);
            expect(
              item.keys,
              containsAll([
                'id',
                'displayName',
                'help_tags',
                'sharedRequests',
                'sharedContexts',
                'myVote',
              ]),
              reason: '$item',
            );
            expect(item['displayName'], person['displayName'], reason: id);
            expect(item['help_tags'], person['help_tags'], reason: id);
            expect(
              item['sharedRequests'],
              person['sharedRequests'],
              reason: id,
            );
            expect(item['sharedContexts'], isA<List<Object?>>(), reason: id);
            expect(item['myVote'], 1, reason: '$item');
            if (jsonRows(item['help_tags']).isNotEmpty) withHelpTags++;
          }
          expect(withHelpTags, 1, reason: 'Help evidence was seeded once');
          expect(
            jsonRows(
              listed[asked.indexOf(people[1])]['sharedRequests'],
            ).map((row) => row['id']),
            [request],
          );
        },
      );

      test(
        'omits a help tag I removed despite network evidence and exposes no '
        'raw MeritRank score',
        () async {
          final witness = await data.createUser('Garden witness');
          final peer = await data.createUser('Garden helper');
          await data.voteFor(viewer, peer);
          await _seedHelpEvidence(harness, viewer, peer, witness);
          await _cacheVisibility(harness, viewer, peer);
          token = await data.token(viewer);
          expect(
            jsonRows(
              (await items([peer])).single['help_tags'],
            ).map((tag) => tag['tag']),
            contains('pets'),
          );

          await harness.oauth.query(
            '''
INSERT INTO public.person_capability_event
  (id, observer_user_id, subject_user_id, tag_slug, source_type, is_negative)
VALUES (@id, @viewer, @peer, 'pets', 0, true)
''',
            {'id': generateId('CE'), 'viewer': viewer, 'peer': peer},
          );
          final response = await call([peer]);
          final item = jsonRows(readToolOutput(response)['items']).single;
          final tags = jsonRows(item['help_tags']).map((tag) => tag['tag']);
          expect(tags, isNot(contains('pets')));
          expect(tags, isNotEmpty);
          expect(item['help_tags'], (await dossier(peer))['help_tags']);
          final keys = _allKeys(jsonDecode(response.body));
          expect(
            keys.where(
              (key) => RegExp(
                'score|merit|^mr|rank',
                caseSensitive: false,
              ).hasMatch(key),
            ),
            isEmpty,
            reason: '$keys',
          );
          expect(jsonEncode(item), isNot(contains(witness)));
        },
      );

      test(
        'returns a bare unavailable item for a missing ID, a person I cannot '
        'read and a person who blocked me, with no counts',
        () async {
          final readable = await data.createUser('Anna K.');
          await data.voteFor(viewer, readable);
          const strangerName = 'Unrelated organizer';
          final stranger = await data.createUser(strangerName);
          const blockerName = 'Former neighbour';
          final blocker = await data.createUser(blockerName);
          await data.voteFor(viewer, blocker);
          await data.voteFor(blocker, viewer);
          await harness.oauth.query(
            'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) '
            'VALUES (@blocker, @viewer, @blocker)',
            {'blocker': blocker, 'viewer': viewer},
          );
          token = await data.token(viewer);
          final missing = generateId('U');

          final response = await call([missing, readable, stranger, blocker]);
          final output = readToolOutput(response);
          final listed = jsonRows(output['items']);
          expect(listed.map((item) => item['id']), [
            missing,
            readable,
            stranger,
            blocker,
          ]);
          for (final id in [missing, stranger, blocker]) {
            expect(
              listed.singleWhere((item) => item['id'] == id),
              {'id': id, 'status': 'unavailable'},
            );
          }
          expect(
            listed.singleWhere((item) => item['id'] == readable)['status'],
            isNot('unavailable'),
          );
          expect(
            _allKeys(output).where(
              (key) =>
                  RegExp('count|total', caseSensitive: false).hasMatch(key),
            ),
            isEmpty,
          );
          expect(response.body, isNot(contains(strangerName)));
          expect(response.body, isNot(contains(blockerName)));
        },
      );

      test('returns one item for a repeated ID', () async {
        final person = await data.createUser('Anna K.');
        await data.voteFor(viewer, person);
        token = await data.token(viewer);

        final listed = await items([person, person]);
        expect(listed, hasLength(1));
        expect(listed.single['id'], person);
      });

      test(
        'accepts exactly 100 IDs and rejects an empty list or 101 IDs without '
        'returning items',
        () async {
          token = await data.token(viewer);
          final hundred = [for (var i = 0; i < 100; i++) generateId('U')];

          expect(await items(hundred), hasLength(100));
          for (final ids in [
            <String>[],
            [...hundred, generateId('U')],
          ]) {
            final response = await call(ids);
            _expectInvalidArguments(response);
            expect(response.body, isNot(contains('"items"')));
          }
        },
      );
    });
  });

  final counter = QueryCounter();
  await McpPgFixture.register(
    'people_context_statements',
    beforeStart: () async {
      getIt
        ..skipDoubleRegistration = true
        ..registerFactory<TenturaDb>(
          () => TenturaDb.scoped(
            getIt<MainDbPool>(),
            scopeInterceptor: () => counter,
          ),
        );
      addTearDown(() => getIt.skipDoubleRegistration = false);
    },
    (fixture) {
      test(
        'batch profiles give both block directions and missing IDs the same unavailable result at constant SQL cost',
        () async {
          final mcp = fixture();
          final people = PeopleReadPgFixture(mcp);
          final viewer = await KnowledgeViewer.create(
            mcp,
            await people.createUser('Owner'),
          );
          final ids = <String>[];
          for (var i = 0; i < 50; i++) {
            final id = await people.createUser('Member $i');
            await people.voteFor(viewer.id, id);
            ids.add(id);
          }
          final blocker = await people.createUser('Secret blocker');
          final blocked = await people.createUser('Secret blocked');
          final missing = generateId('U');
          for (final id in [blocker, blocked]) {
            await people.voteFor(viewer.id, id);
            await people.voteFor(id, viewer.id);
          }
          await _block(mcp, blocker, viewer.id);
          await _block(mcp, viewer.id, blocked);
          Future<JsonObject> batch(List<String> requested) =>
              viewer.read(_tool, {
                'person_ids': requested,
                // Keep the legacy context-only unavailable shape intact.
                'include_profile': true,
              });
          final requested = [ids.first, blocker, blocked, missing];
          await batch(ids); // warm the viewer caches
          Future<(int, JsonObject)> measure(List<String> requested) async {
            counter.reset();
            final output = await batch(requested);
            final count = counter.count;
            expect(output.keys, ['items']);
            final rows = jsonRows(output['items']);
            expect(rows.map((item) => item['id']), orderedEquals(requested));
            for (final item in rows.where((row) => ids.contains(row['id']))) {
              expect(item, containsPair('myVote', 1));
            }
            return (count, output);
          }

          final (one, _) = await measure([ids.first]);
          expect(one, greaterThan(0));
          expect((await measure(ids)).$1, one);
          final (mixed, output) = await measure(requested);
          expect(
            mixed,
            one,
            reason: 'Blocked and missing IDs must not trigger lookups per ID',
          );
          final (largeMixed, large) = await measure([
            ...ids.take(47),
            blocker,
            blocked,
            missing,
          ]);
          expect(largeMixed, mixed);
          final rows = jsonRows(output['items']);
          final restricted = rows.skip(1).toList();
          expect(jsonRows(large['items']).skip(47).toList(), restricted);
          final code = restricted.first['code'];
          expect(
            code,
            isA<String>().having((s) => s.trim(), 'reason code', isNotEmpty),
          );
          final reference = {...restricted.first}..remove('id');
          expect(reference, {'status': 'unavailable', 'code': code});
          for (final row in restricted) {
            final restriction = {...row}..remove('id');
            expect(jsonEncode(restriction), jsonEncode(reference));
          }
          expect(rows.first['displayName'], readText('Member 0'));
          expect(rows.first['myVote'], 1);
          expect(
            rows.first.keys,
            containsAll(['help_tags', 'sharedRequests', 'sharedContexts']),
          );
          // Permuting unavailable inputs must not cause a sort by cause.
          final reversed = await batch(requested.reversed.toList());
          expect(reversed, {'items': rows.reversed.toList()});
          for (final name in ['Secret blocker', 'Secret blocked']) {
            expect(jsonEncode(output), isNot(contains(name)));
          }
          // UsersFetchByIds profile fields must be available for the visible
          // person, not just the existing short name and help tags.
          final created =
              (await mcp.oauth.query(
                    'SELECT created_at FROM public."user" WHERE id = @id',
                    {'id': ids.first},
                  )).single.single!
                  as DateTime;
          expect(rows.first['createdAt'], isA<String>());
          expect(
            DateTime.parse(rows.first['createdAt']! as String).toUtc(),
            created.toUtc(),
          );
        },
      );

      test(
        'reads 50 people with the same number of SQL statements as one',
        () async {
          final harness = fixture();
          final data = PeopleReadPgFixture(harness);
          final viewer = await data.createUser('Garden organizer');
          final request = await data.createRequest(viewer, 'Plant new trees');
          final people = [
            for (var i = 0; i < 50; i++) generateId('U'),
          ];
          await harness.oauth.query(
            '''
INSERT INTO public."user" (id, display_name, public_key)
SELECT id, 'Neighbour ' || ord, encode(convert_to(rpad(id, 32, '0'), 'UTF8'), 'base64')
FROM unnest(@ids::text[]) WITH ORDINALITY AS p(id, ord)
''',
            {'ids': TypedValue(Type.textArray, people)},
          );
          await harness.oauth.query(
            '''
INSERT INTO public.vote_user (subject, object, amount)
SELECT @viewer, id, 1 FROM unnest(@ids::text[]) AS p(id)
''',
            {'viewer': viewer, 'ids': TypedValue(Type.textArray, people)},
          );
          await harness.oauth.query(
            '''
INSERT INTO public.beacon_participant
  (beacon_id, user_id, role, status, room_access)
SELECT @request, id, 2, 0, 3 FROM unnest(@ids::text[]) AS p(id)
''',
            {'request': request, 'ids': TypedValue(Type.textArray, people)},
          );
          final token = await data.token(viewer);

          Future<(int, List<JsonObject>)> measured(
            String tool,
            JsonObject args,
          ) async {
            counter.reset();
            final response = await callPeopleReadTool(
              harness,
              token,
              tool,
              args,
            );
            final count = counter.count;
            final output = readToolOutput(response);
            return (count, jsonRows(output['items'] ?? const <Object?>[]));
          }

          // The counter sees the server's statements on this connection.
          final (dossierCount, _) = await measured(personGetTool, {
            'person_id': people.first,
          });
          expect(dossierCount, greaterThan(0));

          // Warm any per-viewer caches before measuring.
          await measured(_tool, {'person_ids': people});
          final (one, oneItems) = await measured(_tool, {
            'person_ids': [people.first],
          });
          final (fifty, fiftyItems) = await measured(_tool, {
            'person_ids': people,
          });
          expect(oneItems, hasLength(1));
          expect(fiftyItems, hasLength(50));
          for (final item in [...oneItems, ...fiftyItems]) {
            expect(item['status'], isNot('unavailable'), reason: '$item');
          }
          expect(one, greaterThan(0));
          expect(
            fifty,
            one,
            reason: 'A batch must not issue statements per person',
          );
        },
      );
    },
  );
}

Set<String> _allKeys(Object? value) => switch (value) {
  final Map<String, Object?> map => {
    ...map.keys,
    for (final child in map.values) ..._allKeys(child),
  },
  final List<Object?> list => {for (final child in list) ..._allKeys(child)},
  _ => const {},
};

/// The invalid-arguments rejection: a JSON-RPC -32602 error or a tool error.
void _expectInvalidArguments(http.Response response) {
  expect(response.statusCode, 200, reason: response.body);
  final body = jsonDecode(response.body) as JsonObject;
  if (body['error'] case final JsonObject error) {
    expect(error, containsPair('code', -32602), reason: response.body);
    return;
  }
  expect(requireResult(response)['isError'], isTrue, reason: response.body);
}

Future<void> _cacheVisibility(
  McpPgFixture harness,
  String viewer,
  String peer,
) => harness.oauth.query(
  '''
INSERT INTO public.person_visible_set_cache
  (viewer_id, ctx, mr_epoch, trust_gen, peer_ids)
VALUES (
  @viewer, '',
  coalesce((SELECT epoch FROM public.mr_publish_epoch WHERE id = true), 0),
  (SELECT generation FROM public.visibility_trust_generation WHERE id = true),
  @peers::text[]
)
''',
  {
    'viewer': viewer,
    'peers': TypedValue(Type.textArray, [peer]),
  },
);

/// Own outcome and forwarding events plus one admitted witness's network
/// evidence, as in the person dossier help-tag tests.
Future<void> _seedHelpEvidence(
  McpPgFixture harness,
  String viewer,
  String peer,
  String witness,
) async {
  await harness.oauth.query(
    '''
INSERT INTO public.person_capability_event
  (id, observer_user_id, subject_user_id, tag_slug, source_type)
VALUES (@outcome, @viewer, @peer, 'transport', 3),
       (@forward, @viewer, @peer, 'tools', 1)
''',
    {
      'outcome': generateId('CE'),
      'forward': generateId('CE'),
      'viewer': viewer,
      'peer': peer,
    },
  );
  await getIt<WitnessWindowPort>().storeWindow(
    egoId: viewer,
    normalizedContext: '',
    weights: [WitnessWeight(witnessUserId: witness, m: 1, admitted: true)],
  );
  await harness.oauth.query(
    '''
INSERT INTO public.capability_evidence_edge
  (observer_user_id, subject_user_id, tag_slug, s_out, s_seed)
VALUES (@witness, @peer, 'pets', 2, 1),
       (@witness, @peer, 'storage', 0, 1)
''',
    {'witness': witness, 'peer': peer},
  );
}

Future<void> _block(
  McpPgFixture mcp,
  String by,
  String target,
) => mcp.oauth.query(
  'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) VALUES (@by, @target, @by)',
  {'by': by, 'target': target},
);
