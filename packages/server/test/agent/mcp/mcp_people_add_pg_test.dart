@Tags(['pg'])
library;

import 'dart:convert';

import 'package:shelf_plus/shelf_plus.dart' show Request;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/disposable_pg_target.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

const _tool = 'tentura_people_add';
const _rows = [
  {
    'name': 'Alice',
    'emails': ['alice@example.com'],
  },
  {
    'name': 'Boris',
    'emails': ['boris@example.com'],
  },
  {
    'name': 'Already saved',
    'emails': ['clara@example.com'],
  },
];

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_MCP_PEOPLE_ADD_TEST_DB',
    defaultNamePrefix: 'tentura_test_mcp_people_add',
  );
  final skip = await pgSkipReason(target);

  group('Adding people through MCP', () {
    late McpPgFixture harness;
    late String owner;
    late String token;
    late String grant;
    late String known;

    setUpAll(() async {
      harness = McpPgFixture(
        await startTokenFixture(
          target,
          contactMatchHmacKeys: '1:people-add-test-key',
        ),
        requestContext: const {},
      );
    });

    Future<List<List<Object?>>> contacts() async => [
      for (final row in await harness.oauth.query(
        '''
SELECT p.id, p.display_name, c.kind, c.value
FROM public.phantom p
LEFT JOIN public.phantom_contact_point c ON c.phantom_id = p.id
WHERE p.owner_id = @owner
ORDER BY p.display_name COLLATE "C"
''',
        {'owner': owner},
      ))
        row.toList(),
    ];

    Future<void> expectCounts({
      required int phantoms,
      required int points,
    }) async {
      final counts = await harness.oauth.query(
        '''
WITH owned AS (SELECT id FROM public.phantom WHERE owner_id = @owner)
SELECT (SELECT count(*) FROM owned) AS phantoms,
       (SELECT count(*) FROM public.phantom_contact_point
        WHERE phantom_id IN (SELECT id FROM owned)) AS contact_points
''',
        {'owner': owner},
      );
      final row = counts.single.toColumnMap();
      expect(row['phantoms'], phantoms, reason: 'Owner phantom count');
      expect(
        row['contact_points'],
        points,
        reason: 'Owner contact point count',
      );
    }

    Future<List<List<Object?>>> effects(String operation) async => [
      for (final row in await harness.oauth.query(
        '''
SELECT entity_kind, entity_id, outcome FROM public.agent_operation_effect
WHERE grant_id = @grant::uuid AND tool = @tool AND operation_id = @operation
''',
        {'grant': grant, 'tool': _tool, 'operation': operation},
      ))
        row.toList(),
    ];

    setUp(() async {
      final oauth = harness.oauth;
      await oauth.reset();
      final people = PeopleReadPgFixture(harness);
      owner = await people.createUser('Owner');
      token = await people.token(owner, scopes: ['people.write']);
      grant =
          (await oauth.query(
                'SELECT id::text FROM public.agent_grant WHERE user_id = @owner',
                {'owner': owner},
              )).single.single!
              as String;

      // Seed through the app, not another agent operation: matching must work
      // across transports, with only the email hash left in storage.
      final appToken = getIt<AuthCase>().issueAccessToken(owner).rawToken;
      final response = await oauth.api(
        Request(
          'POST',
          Uri.parse(oauth.origin).resolve('/api/v2/graphql'),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer $appToken',
          },
          body: jsonEncode({
            'query': '''
mutation ImportClara {
  phantomCreateBatch(rows: [{name: "Clara", emails: ["clara@example.com"]}], keepContacts: false) {
    created { id }
  }
}
''',
          }),
        ),
      );
      final body = jsonDecode(await response.readAsString()) as JsonObject;
      expect(body['errors'], isNull, reason: jsonEncode(body));
      final batch =
          (body['data']! as JsonObject)['phantomCreateBatch']! as JsonObject;
      known = jsonRows(batch['created']).single['id']! as String;
      await expectCounts(phantoms: 1, points: 1);
      expect(await contacts(), [
        [known, 'Clara', 'email', null],
      ]);
      expect(await effects('op-1'), isEmpty);
    });

    Future<JsonObject> add(String operation) async {
      final response = await harness.probe.post(
        'tools/call',
        token: token,
        revision: '2025-11-25',
        params: {
          'name': _tool,
          'arguments': {'operation_id': operation, 'rows': _rows},
        },
      );
      final result = requireResult(response);
      expect(result['isError'], isNot(true), reason: response.body);
      // The first call adds two people. Neither replay nor a new operation
      // may add another phantom (even without an email) or contact point.
      await expectCounts(phantoms: 3, points: 3);
      return result['structuredContent']! as JsonObject;
    }

    Matcher importedRow(int index, String id) => allOf(
      containsPair('rowIndex', index),
      containsPair('id', id),
    );

    Future<List<String>> expectMixedResult(JsonObject result) async {
      final saved = await contacts();
      expect(saved, hasLength(3));
      final ids = saved.map((row) => row.first! as String).toList();
      expect(ids.toSet(), hasLength(3));
      expect(saved, [
        [ids[0], 'Alice', 'email', 'alice@example.com'],
        [ids[1], 'Boris', 'email', 'boris@example.com'],
        [known, 'Clara', 'email', null],
      ]);
      expect(
        result['created'],
        unorderedEquals([importedRow(0, ids[0]), importedRow(1, ids[1])]),
      );
      expect(result['existing'], [importedRow(2, known)]);
      return ids;
    }

    test(
      'each new or existing person has a matching created or skipped effect',
      () async {
        final ids = await expectMixedResult(await add('op-1'));
        expect(
          await effects('op-1'),
          unorderedEquals([
            ['phantom', ids[0], 'created'],
            ['phantom', ids[1], 'created'],
            ['phantom', known, 'skipped'],
          ]),
        );
      },
    );

    test(
      'a retry replays ids and effects once; a new operation finds everyone existing',
      () async {
        final ids = await expectMixedResult(await add('op-1'));
        final saved = await contacts();
        final recorded = await effects('op-1');
        expect(recorded, hasLength(3));

        expect(await expectMixedResult(await add('op-1')), ids);
        expect(await contacts(), saved);
        expect(await effects('op-1'), unorderedEquals(recorded));

        final next = await add('op-2');
        expect(next['created'], isEmpty);
        expect(
          next['existing'],
          unorderedEquals([
            for (final (index, id) in ids.indexed) importedRow(index, id),
          ]),
        );
        expect(await contacts(), saved);
        expect(
          await effects('op-2'),
          unorderedEquals([
            for (final id in ids) ['phantom', id, 'skipped'],
          ]),
        );
      },
    );
  }, skip: skip);
}
