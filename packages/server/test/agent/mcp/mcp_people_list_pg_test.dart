@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

Future<void> main() => McpPgFixture.register('people_list', (fixture) {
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
                await callPeopleReadTool(harness, token, peopleListTool, args),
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

    test('accepts a limit of 100 and rejects 101 as invalid params', () async {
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
    });
  });
});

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
