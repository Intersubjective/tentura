@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/disposable_pg_target.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_tool_error_fixture.dart';

const _tool = 'tentura_people_add';
const _key = 'assistant-contact-K';
const _row = {
  'name': 'Dana',
  'emails': ['dana@example.com'],
  'client_key': _key,
};

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_MCP_PEOPLE_ADD_MERGED_KEY_TEST_DB',
    defaultNamePrefix: 'tentura_test_mcp_people_add_merged_key',
  );
  final skip = await pgSkipReason(target);

  group('Re-importing a client_key whose person has since joined', () {
    late McpPgFixture harness;
    late String owner;
    late String joiner;
    late String token;
    late String firstId;

    setUpAll(() async {
      harness = McpPgFixture(
        await startTokenFixture(
          target,
          contactMatchHmacKeys: '1:people-add-test-key',
        ),
        requestContext: const {},
      );
    });

    Future<JsonObject> call(
      String operation, {
      bool dryRun = false,
    }) async {
      final response = await harness.probe.post(
        'tools/call',
        token: token,
        revision: '2025-11-25',
        params: {
          'name': _tool,
          'arguments': {
            'operation_id': operation,
            'rows': [_row],
            if (dryRun) 'dry_run': true,
          },
        },
      );
      final result = requireResult(response);
      expect(result['isError'], isNot(true), reason: response.body);
      return result['structuredContent']! as JsonObject;
    }

    Future<JsonObject> callRows(String operation, List<Object?> rows) async {
      final response = await harness.probe.post(
        'tools/call',
        token: token,
        revision: '2025-11-25',
        params: {
          'name': _tool,
          'arguments': {'operation_id': operation, 'rows': rows},
        },
      );
      return requireResult(response);
    }

    Future<int> count(String sql) async =>
        (await harness.oauth.query(sql, {'owner': owner})).single.single!
            as int;

    setUp(() async {
      await harness.oauth.reset();
      final people = PeopleReadPgFixture(harness);
      owner = await people.createUser('Owner');
      joiner = await people.createUser('Dana Joined');
      token = await people.token(owner, scopes: ['people.write']);
      final first = await call('op-1');
      firstId =
          (first['created']! as List).cast<Map<String, Object?>>().single['id']!
              as String;
      // The contact joins: the real merge engine merges the phantom into the
      // joiner, whatever it does with the key row.
      final merged = await getIt<PhantomMergeCase>().merge(
        ownerId: owner,
        phantomId: firstId,
        userId: joiner,
        origin: 1,
      );
      expect(merged, isA<PhantomMerged>());
    });

    tearDown(
      () => harness.oauth.query(
        'DROP TRIGGER IF EXISTS test_refuse_key_bind '
        'ON public.phantom_client_key',
      ),
    );

    List<Map<String, Object?>> bucket(JsonObject result, String name) =>
        (result[name]! as List).cast<Map<String, Object?>>();

    /// The bucket that holds row 0: the key is either recognised (existing
    /// or conflict) or, when the merge released it, a new person. It is
    /// never refused, dropped or listed twice.
    String rowZeroBucket(JsonObject result) {
      expect(result['refused'], isEmpty);
      final holders = [
        for (final name in ['created', 'existing', 'conflicts'])
          if (bucket(result, name).any((r) => r['rowIndex'] == 0)) name,
      ];
      expect(holders, hasLength(1), reason: '$result');
      return holders.single;
    }

    Future<int> phantoms() => count(
      'SELECT count(*)::int FROM public.phantom WHERE owner_id = @owner',
    );

    Future<int> keys() => count(
      'SELECT count(*)::int FROM public.phantom_client_key '
      'WHERE owner_id = @owner',
    );

    test(
      'a new operation after the merge is answered, binds the key once, '
      'and never creates a second person for a recognised key',
      () async {
        final bucketName = await call('op-2').then(rowZeroBucket);
        expect(await keys(), 1);
        expect(await phantoms(), bucketName == 'created' ? 2 : 1);
      },
    );

    test(
      'a retry of the same operation returns the same reported key',
      () async {
        final first = await call('op-2');
        rowZeroBucket(first);
        final second = await call('op-2');
        rowZeroBucket(second);
        expect(second['created'], first['created']);
        expect(second['existing'], first['existing']);
        expect(second['conflicts'], first['conflicts']);
      },
    );

    test(
      'dry run is answered, matches the real outcome, and writes nothing',
      () async {
        final previewed = rowZeroBucket(await call('op-3', dryRun: true));
        expect(await phantoms(), 1);
        expect(await keys(), 1);
        expect(rowZeroBucket(await call('op-3b')), previewed);
      },
    );

    test(
      'a batch with the known key and a fresh key still creates the fresh one',
      () async {
        final result = await callRows('op-4', [
          _row,
          {
            'name': 'Eve',
            'emails': ['eve@example.com'],
            'client_key': 'assistant-contact-E',
          },
        ]);
        expect(result['isError'], isNot(true));
        final out = result['structuredContent']! as JsonObject;
        expect(bucket(out, 'created'), contains(containsPair('rowIndex', 1)));
        rowZeroBucket(out);
        expect(await keys(), 2);
      },
    );

    test(
      'a refused key bind is a coded error and releases the operation, so '
      'the same batch succeeds once the cause is gone',
      () async {
        const fresh = {
          'name': 'Tess',
          'emails': ['tess@example.com'],
          'client_key': 'assistant-contact-T',
        };
        await harness.oauth.query(r'''
CREATE OR REPLACE FUNCTION public.test_refuse_key_bind() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'duplicate key value' USING ERRCODE = '23505';
END $$
''');
        await harness.oauth.query('''
CREATE TRIGGER test_refuse_key_bind BEFORE INSERT
ON public.phantom_client_key
FOR EACH ROW EXECUTE FUNCTION public.test_refuse_key_bind()
''');

        final failed = await callRows('op-5', [fresh]);
        expect(failed['isError'], true, reason: '$failed');
        final body = jsonEncode(failed);
        expect(
          toolErrorDetails(failed),
          isA<Map<String, Object?>>().having(
            (m) => m['code'],
            'code',
            isNotNull,
          ),
          reason: body,
        );
        expect(body, isNot(contains('duplicate key')), reason: body);
        expect(body, isNot(contains('PgException')), reason: body);
        // The failed transaction left nothing behind.
        expect(await phantoms(), 1);
        expect(await keys(), 1);

        await harness.oauth.query(
          'DROP TRIGGER test_refuse_key_bind ON public.phantom_client_key',
        );
        // Released claim: the same operation id and a new one both succeed.
        final same = await callRows('op-5', [fresh]);
        expect(same['isError'], isNot(true), reason: '$same');
        final other = await callRows('op-6', [
          {
            'name': 'Uma',
            'emails': ['uma@example.com'],
            'client_key': 'assistant-contact-U',
          },
        ]);
        expect(other['isError'], isNot(true), reason: '$other');
        expect(await keys(), 3);
      },
    );
  }, skip: skip);
}
