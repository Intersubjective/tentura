@Tags(['pg'])
library;

import 'dart:convert';

import 'package:shelf_plus/shelf_plus.dart' show Request;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';

const _tool = 'tentura_tags_apply';

// Each tag carries its own operations so a new tag can receive members
// without the caller having to know its server-generated ID.
JsonObject _tag({
  String? id,
  String? name,
  String? glyph,
  int? color,
  List<JsonObject> ops = const [],
}) => {
  'id': ?id,
  'name': ?name,
  'glyph': ?glyph,
  'color': ?color,
  'ops': ops,
};

JsonObject _member(String id, {String op = 'add'}) => {
  'personId': id,
  'op': op,
  'source': 0,
};

Future<void> main() => McpPgFixture.register('tags_apply', (fixture) {
  group('Managing tags and memberships through MCP', () {
    late McpPgFixture harness;
    late PeopleReadPgFixture people;
    late String owner;
    late String token;

    setUp(() async {
      harness = fixture();
      people = PeopleReadPgFixture(harness);
      owner = await people.createUser('Tag owner');
      token = await people.token(owner, scopes: ['people.write']);
    });

    Future<JsonObject> apply(
      String operation,
      List<JsonObject> changes, {
      bool refused = false,
    }) async {
      final response = await harness.probe.post(
        'tools/call',
        token: token,
        revision: '2025-11-25',
        params: {
          'name': _tool,
          'arguments': {'operation_id': operation, 'tags': changes},
        },
      );
      final result = requireResult(response);
      expect(
        result['isError'],
        refused ? isTrue : isNot(true),
        reason: response.body,
      );
      expect(
        refused ? toolErrorDetails(result) : result['structuredContent'],
        refused ? containsPair('code', isNotEmpty) : isA<JsonObject>(),
        reason: response.body,
      );
      return result;
    }

    Future<List<JsonObject>> rows(String sql) async => [
      for (final row in await harness.oauth.query(sql, {'owner': owner}))
        row.toColumnMap(),
    ];

    Future<List<JsonObject>> tags() => rows('''
SELECT id, name, glyph, color, ord FROM public.person_tag
WHERE owner_id = @owner ORDER BY id
''');

    Future<List<JsonObject>> members() => rows('''
SELECT tag_id, person_id, source, membership_id FROM public.person_tag_member
WHERE owner_id = @owner ORDER BY tag_id, person_id
''');

    Future<JsonObject> state() async => {
      'tags': await tags(),
      'members': await members(),
    };

    Future<List<JsonObject>> operationRows(String operation) async {
      final grant = (await harness.oauth.query(
        'SELECT id::text FROM public.agent_grant WHERE user_id = @owner',
        {'owner': owner},
      )).single.single;
      return [
        for (final row in await harness.oauth.query(
          '''
SELECT state, undo_handle::text AS undo_handle FROM public.agent_operation
WHERE grant_id = @grant::uuid AND tool = @tool AND operation_id = @operation
''',
          {'grant': grant, 'tool': _tool, 'operation': operation},
        ))
          row.toColumnMap(),
      ];
    }

    Future<void> restore(String operation) async {
      final recorded = await operationRows(operation);
      expect(recorded, hasLength(1));
      final handle = recorded.single['undo_handle'];
      expect(handle, isA<String>().having((id) => id, 'handle', isNotEmpty));

      // Exercise the app's restore mutation with the opaque handle. The
      // handle form of personTagRestore resolves the snapshot on the server;
      // the test must not reconstruct it or change the tables to help undo.
      final appToken = getIt<AuthCase>().issueAccessToken(owner).rawToken;
      final response = await harness.oauth.api(
        Request(
          'POST',
          Uri.parse(harness.oauth.origin).resolve('/api/v2/graphql'),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer $appToken',
          },
          body: jsonEncode({
            'query': r'''
mutation RestoreAppliedTags($undoHandle: String!, $clientOpId: String!) {
  personTagRestore(undoHandle: $undoHandle, clientOpId: $clientOpId) {
    __typename
  }
}
''',
            'variables': {
              'undoHandle': handle,
              'clientOpId': 'undo-$operation',
            },
          }),
        ),
      );
      final body = await response.readAsString();
      expect(response.statusCode, 200, reason: body);
      final result = jsonDecode(body) as JsonObject;
      expect(result['errors'], isNull, reason: body);
      expect(result['data'], containsPair('personTagRestore', anything));
    }

    Future<List<String>> createPeople(int count) async => [
      for (var i = 0; i < count; i++) await people.createUser('Contact $i'),
    ];

    void expectMembers(
      List<JsonObject> actual,
      List<JsonObject> savedTags,
      Map<String, List<String>> byTagName,
    ) {
      expect(
        savedTags.map((tag) => tag['name']),
        unorderedEquals(byTagName.keys),
      );
      final idByName = {for (final tag in savedTags) tag['name']: tag['id']};
      expect(
        actual.map((row) => (row['tag_id'], row['person_id'])),
        unorderedEquals([
          for (final entry in byTagName.entries)
            for (final person in entry.value) (idByName[entry.key], person),
        ]),
      );
    }

    test('creates two tags with 30 memberships once across a replay', () async {
      final ids = await createPeople(30);
      final expected = {
        'Neighbours': ids.take(15).toList(),
        'Gardeners': ids.skip(15).toList(),
      };
      final changes = [
        for (final entry in expected.entries)
          _tag(name: entry.key, ops: entry.value.map(_member).toList()),
      ];

      final first = await apply('tag-contacts', changes);
      expectMembers(await members(), await tags(), expected);
      final saved = await state();

      final replay = await apply('tag-contacts', changes);
      expect(replay['structuredContent'], first['structuredContent']);
      expect(await state(), saved);
    });

    test(
      'a completed operation retains its undo handle across replay',
      () async {
        const operation = 'tag-with-undo';
        final member = await people.createUser('Contact');
        final changes = [
          _tag(name: 'Neighbours', ops: [_member(member)]),
        ];
        final first = await apply(operation, changes);
        expectMembers(await members(), await tags(), {
          'Neighbours': [member],
        });
        final recorded = await operationRows(operation);
        expect(recorded, [
          allOf(
            containsPair('state', 'done'),
            containsPair('undo_handle', isNotEmpty),
          ),
        ]);
        final saved = await state();

        final replay = await apply(operation, changes);
        expect(replay['structuredContent'], first['structuredContent']);
        expect(await operationRows(operation), recorded);
        expect(await state(), saved);
      },
    );

    test(
      'undo removes both new tags and preserves the prior tag state',
      () async {
        const operation = 'create-two-circles';
        final ids = await createPeople(30);
        final existing = await people.createTag(
          owner,
          'Already saved',
          order: 1,
        );
        await people.tagUser(owner, existing, ids.first);
        final before = await state();
        final added = {
          'Neighbours': ids.take(15).toList(),
          'Gardeners': ids.skip(15).toList(),
        };

        await apply(operation, [
          for (final entry in added.entries)
            _tag(name: entry.key, ops: entry.value.map(_member).toList()),
        ]);
        expectMembers(await members(), await tags(), {
          'Already saved': [ids.first],
          ...added,
        });

        await restore(operation);
        expect(await state(), before);
      },
    );

    test(
      'undo restores the original tag fields and both memberships',
      () async {
        const operation = 'edit-circle-and-remove-member';
        final tag = await people.createTag(owner, 'Neighbours', order: 1);
        final ids = await createPeople(2);
        for (final id in ids) {
          await people.tagUser(owner, tag, id);
        }
        final originalTag = (await tags()).single;
        final originalMembers = await members();
        expect(
          originalMembers.map((row) => row['person_id']),
          unorderedEquals(ids),
        );
        final before = await state();

        await apply(operation, [
          _tag(
            id: tag,
            name: 'Gardeners',
            glyph: 'G',
            color: 5,
            ops: [_member(ids.first, op: 'remove')],
          ),
        ]);
        expect(await tags(), [
          {...originalTag, 'name': 'Gardeners', 'glyph': 'G', 'color': 5},
        ]);
        expect(await members(), [
          originalMembers.singleWhere((row) => row['person_id'] == ids.last),
        ]);

        await restore(operation);
        expect(await state(), before);
      },
    );

    test('refuses a 51st tag and explains the 50-tag limit', () async {
      for (var i = 1; i <= 50; i++) {
        await people.createTag(owner, 'Circle $i', order: i);
      }
      final member = await people.createUser('Contact');
      final before = await state();
      expect(before['tags'], hasLength(50));

      final result = await apply('over-cap', [
        _tag(name: 'One more circle', ops: [_member(member)]),
      ], refused: true);

      expect(
        jsonRows(result['content']).map((item) => item['text']),
        contains(contains('50')),
      );
      expect(await state(), before);
    });

    test('updates an existing tag in place by ID', () async {
      final id = await people.createTag(owner, 'Neighbours', order: 1);
      final before = (await tags()).single;

      await apply('edit-tag', [
        _tag(id: id, name: 'Gardeners', glyph: 'G', color: 5),
      ]);

      expect(await tags(), [
        {...before, 'name': 'Gardeners', 'glyph': 'G', 'color': 5},
      ]);
    });

    test('removes only the membership named in the call', () async {
      final id = await people.createTag(owner, 'Neighbours', order: 1);
      final ids = await createPeople(2);
      for (final person in ids) {
        await people.tagUser(owner, id, person);
      }
      final before = await members();
      expect(before.map((row) => row['person_id']), unorderedEquals(ids));

      await apply('untag-contact', [
        _tag(
          id: id,
          ops: [_member(ids.first, op: 'remove')],
        ),
      ]);

      expect(await members(), [
        before.singleWhere((row) => row['person_id'] == ids.last),
      ]);
    });

    test('applies all 402 membership operations in one tool call', () async {
      final ids = await createPeople(201);
      final expected = {'Neighbours': ids, 'Gardeners': ids};

      await apply('tag-two-large-circles', [
        for (final entry in expected.entries)
          _tag(name: entry.key, ops: entry.value.map(_member).toList()),
      ]);

      expectMembers(await members(), await tags(), expected);
    });

    test('refuses a 33-character name without writes and accepts 32', () async {
      final member = await people.createUser('Contact');
      final before = await state();
      final valid = _tag(name: 'N' * 32, ops: [_member(member)]);
      await apply('long-name', [
        {...valid, 'name': 'N' * 33},
      ], refused: true);
      expect(await state(), before);

      await apply('max-name', [valid]);
      expectMembers(await members(), await tags(), {
        'N' * 32: [member],
      });
    });

    test(
      'refuses colours outside 0–7 without changes and accepts both endpoints',
      () async {
        final id = await people.createTag(owner, 'Neighbours', order: 1);
        final before = await state();
        for (final color in [8, -1]) {
          await apply('invalid-colour-$color', [
            _tag(id: id, name: 'Gardeners', glyph: 'G', color: color),
          ], refused: true);
          expect(await state(), before);
        }
        for (final color in [7, 0]) {
          await apply('valid-colour-$color', [_tag(id: id, color: color)]);
          expect(await tags(), [
            allOf(containsPair('id', id), containsPair('color', color)),
          ]);
        }
      },
    );

    test(
      'refuses empty and whitespace glyphs without creating any tags or members',
      () async {
        final member = await people.createUser('Contact');
        final before = await state();
        for (final (index, glyph) in ['', 'a b'].indexed) {
          await apply('invalid-glyph-$index', [
            _tag(name: 'Valid circle', glyph: 'V', ops: [_member(member)]),
            _tag(name: 'Invalid circle', glyph: glyph, ops: [_member(member)]),
          ], refused: true);
          expect(await state(), before);
        }
      },
    );
  });
});
