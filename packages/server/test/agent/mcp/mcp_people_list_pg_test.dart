@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'mcp_knowledge_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

Future<void> main() async {
  final noHasura = await knowledgeHasuraSkipReason();
  await McpPgFixture.register('people_list', (fixture) {
    group('People list filtering and pagination', () {
      late McpPgFixture harness;
      late PeopleReadPgFixture data;
      late String owner;

      setUp(() async {
        harness = fixture();
        data = PeopleReadPgFixture(harness);
        owner = await data.createUser('Garden owner');
      });

      test(
        'friends list matches visible positive votes and profile fields from FriendsFetch',
        () async {
          final viewer = await KnowledgeViewer.create(harness, owner);
          final mutual = await data.createUser('Garden helper');
          final trusted = await data.createUser('Garden member');
          final blocker = await data.createUser('Former helper');
          final blocked = await data.createUser('Former member');
          final incoming = await data.createUser('Incoming only');
          for (final peer in [mutual, trusted, blocker, blocked]) {
            await data.voteFor(owner, peer);
          }
          await data.voteFor(mutual, owner);
          await data.voteFor(incoming, owner);
          await _block(harness, blocker, owner);
          await _block(harness, owner, blocked);
          // Disposable PG has no MeritRank extension. FriendsFetch selects the
          // computed scores even when neither friend has a ranking yet.
          await harness.oauth.query('''
CREATE FUNCTION public.mr_node_score(text, text, text)
RETURNS TABLE (src text, dst text, score_cluster_of_src double precision,
               score_cluster_of_dst double precision)
LANGUAGE sql STABLE AS
  'SELECT NULL::text, NULL::text, 0::double precision, 0::double precision WHERE false'
''');
          final graph = await startKnowledgeHasura(harness);
          // Execute the same query and fragments used by FriendsRemoteRepository.
          final query = [
            for (final path in [
              'features/friends/data/gql/friends_fetch',
              'data/gql/user_model',
              'data/gql/image_model',
            ])
              File('../client/lib/$path.graphql').readAsStringSync(),
          ].join('\n');
          final app = await graph(viewer, query);
          final friends = [
            for (final row in jsonRows(app['vote_user']))
              row['user']! as JsonObject,
          ];
          expect(
            friends.map((user) => user['id']),
            unorderedEquals([mutual, trusted]),
          );
          final result = await viewer.read(peopleListTool, {'kind': 'user'});
          final rows = jsonRows(result['people']);
          expect(
            rows.map((row) => row['id']),
            unorderedEquals(friends.map((user) => user['id'])),
          );
          for (final user in friends) {
            final row = rows.singleWhere((row) => row['id'] == user['id']);
            expect(row['kind'], 'user');
            expect(
              row['displayName'],
              readText(user['display_name']! as String),
            );
            expect(row, containsPair('myVote', user['my_vote']));
            expect(row, containsPair('trustsViewer', user['trusts_viewer']));
            expect(
              row,
              containsPair('isMutualFriend', user['is_mutual_friend']),
            );
          }
        },
        timeout: const Timeout(Duration(minutes: 3)),
        skip: noHasura,
      );

      test(
        'people history matches my app list and excludes strangers and blocked peers',
        () async {
          final mcp = harness;
          final people = data;
          final viewer = await KnowledgeViewer.create(
            mcp,
            owner,
          );
          final recent = await people.createUser('Recently trusted');
          final old = await people.createUser('Long-time neighbour');
          final blocked = await people.createUser('Former neighbour');
          final stranger = await people.createUser('Other organizer');
          for (final id in [recent, old, blocked]) {
            await people.voteFor(viewer.id, id);
            await mcp.oauth.query(
              '''
INSERT INTO public.user_trust_edge (subject, object, trust_w, target_w, created_at)
VALUES (@viewer, @peer, 1, 1, now() - @days::int * interval '1 day')
ON CONFLICT (subject, object) DO UPDATE SET created_at = excluded.created_at,
 trust_w = 1, target_w = 1
''',
              {'viewer': viewer.id, 'peer': id, 'days': id == old ? 12 : 1},
            );
          }
          await _block(mcp, blocked, viewer.id);
          final expected = jsonRows(
            await viewer.graph(
              'peopleListMeta',
              'peopleListMeta { id lastInteractionAt newSince newReason }',
            ),
          );
          expect(
            expected.map((row) => row['id']),
            unorderedEquals([old, recent]),
          );
          expect(
            expected.singleWhere((row) => row['id'] == recent)['newReason'],
            'trusted',
          );
          expect(
            expected.singleWhere((row) => row['id'] == old)['newSince'],
            isNull,
          );
          final result = await viewer.read(peopleListTool, {'kind': 'user'});
          final rows = jsonRows(result['people']);
          expect(rows.map((row) => row['id']), unorderedEquals([old, recent]));
          for (final meta in expected) {
            final actual = rows.singleWhere((row) => row['id'] == meta['id']);
            for (final key in ['lastInteractionAt', 'newSince', 'newReason']) {
              expect(
                actual,
                containsPair(key, meta[key]),
                reason: 'People list: $key',
              );
            }
          }
          for (final id in [stranger, blocked]) {
            expect(jsonEncode(result), isNot(contains(id)));
          }
        },
      );

      test(
        'pages through the map and replays the same page for a cursor',
        () async {
          final people = [
            for (final name in ['Anna', 'Boris', 'Clara', 'Clara', 'Daria'])
              await data.createPhantom(owner, name),
          ];
          final token = await data.token(owner);

          Future<JsonObject> page([String? cursor]) async => readToolOutput(
            await callPeopleReadTool(harness, token, peopleListTool, {
              'limit': 2,
              'cursor': ?cursor,
            }),
          );

          final first = await page();
          final cursor = _nextCursor(first);
          final second = await page(cursor);
          expect(await page(cursor), second);
          final third = await page(_nextCursor(second));

          final pages = [
            first,
            second,
            third,
          ].map((page) => jsonRows(page['people']));
          expect(pages.map((rows) => rows.length), [2, 2, 1]);
          expect(
            pages.expand((rows) => rows.map((row) => row['id'])),
            unorderedEquals(people),
          );
          expect(third['nextCursor'], isNull);
        },
      );

      test(
        'lists real people and phantoms and filters by kind and tag',
        () async {
          final anna = await data.createUser('Anna K.');
          await data.voteFor(owner, anna);
          final boris = await data.createPhantom(owner, 'Boris');
          final clara = await data.createPhantom(owner, 'Clara');
          final tag = await data.createTag(owner, 'Neighbours');
          await data.tagUser(owner, tag, anna);
          await data.tagPhantom(owner, tag, boris);
          await data.invite(owner, boris, 'Boris');
          final token = await data.token(owner);

          Future<List<JsonObject>> list([JsonObject args = const {}]) async =>
              jsonRows(
                readToolOutput(
                  await callPeopleReadTool(
                    harness,
                    token,
                    peopleListTool,
                    args,
                  ),
                )['people'],
              );

          expect(
            await list(),
            unorderedEquals([
              _person(anna, 'user', 'Anna K.', [tag], anyOf(isNull, 'none')),
              _person(boris, 'phantom', 'Boris', [tag], 'live'),
              _person(clara, 'phantom', 'Clara', [], 'none'),
            ]),
          );
          expect(
            (await list({'kind': 'phantom'})).map((row) => row['id']),
            unorderedEquals([boris, clara]),
          );
          expect(
            (await list({'tag': tag})).map((row) => row['id']),
            unorderedEquals([anna, boris]),
          );
        },
      );

      test(
        'filters by live invite state and case-insensitive name substring',
        () async {
          final anna = await data.createPhantom(owner, 'Anna K.');
          final jo = await data.createPhantom(owner, 'Jo ANN Marie');
          final boris = await data.createPhantom(owner, 'Boris');
          await data.invite(owner, boris, 'Boris');
          final token = await data.token(owner);

          Future<Iterable<Object?>> ids(JsonObject args) async => jsonRows(
            readToolOutput(
              await callPeopleReadTool(harness, token, peopleListTool, args),
            )['people'],
          ).map((row) => row['id']);

          expect(await ids({'status': 'live'}), [boris]);
          expect(await ids({'query': 'ann'}), unorderedEquals([anna, jo]));
        },
      );

      test(
        'accepts a limit of 100 and rejects 101 as invalid params',
        () async {
          final person = await data.createPhantom(owner, 'Boris');
          final token = await data.token(owner);
          final accepted = await callPeopleReadTool(
            harness,
            token,
            peopleListTool,
            {
              'limit': 100,
            },
          );
          final rejected = await callPeopleReadTool(
            harness,
            token,
            peopleListTool,
            {
              'limit': 101,
            },
          );

          expectMcpError(rejected, -32602);
          final body = jsonDecode(rejected.body) as JsonObject;
          expect(body['error'], containsPair('message', 'Invalid params'));
          expect(jsonRows(readToolOutput(accepted)['people']), [
            containsPair('id', person),
          ]);
        },
      );
    });
  });
}

String _nextCursor(JsonObject page) {
  final cursor = page['nextCursor'];
  expect(cursor, isA<String>().having((value) => value, 'value', isNotEmpty));
  return cursor! as String;
}

Matcher _person(
  String id,
  String kind,
  String name,
  List<String> tags,
  Object? status,
) => allOf(
  containsPair('id', id),
  containsPair('kind', kind),
  containsPair('displayName', readText(name)),
  containsPair('tagIds', unorderedEquals(tags)),
  containsPair('status', status),
);

Future<void> _block(
  McpPgFixture mcp,
  String by,
  String target,
) => mcp.oauth.query(
  'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) VALUES (@by, @target, @by)',
  {'by': by, 'target': target},
);
