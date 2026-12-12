@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'dev_evidence_test_support.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_mcp_router_process.dart' show observedGuideTool;
import 'dev_puppet_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('dev_act_as', (fixture) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start();
  });

  test(
    'an existing non-puppet and an unknown user get the same refusal',
    () async {
      final puppets = DevPuppetPgFixture(fixture().oauth.writer);
      final user = await puppets.createUser();
      final nonPuppet = _rpcError(
        await router.call(overviewTool, {'act_as': user}),
      );
      final unknown = _rpcError(
        await router.call(overviewTool, {'act_as': generateId('U')}),
      );
      expect(nonPuppet['code'], unknown['code']);
      expect(nonPuppet['message'], unknown['message']);
    },
  );

  for (final (label, tool, expected) in [
    ('mailbox', devEmailLatestTool, {'found': false}),
    (
      'notification',
      devNotificationsRenderedTool,
      {'items': const <Object?>[]},
    ),
  ]) {
    test(
      '$label inspection refuses ordinary and unknown accounts alike',
      () async {
        final enabled = await DevMcpRouterFixture.start(
          qaAuthToken: evidenceQaToken,
          contactMatchHmacKeys: evidenceContactKeys,
        );
        final puppets = DevPuppetPgFixture(fixture().oauth.writer);
        final ordinary = await puppets.createUser();
        final unknown = generateId('U');
        for (final actor in [ordinary, unknown]) {
          final error = _rpcError(await enabled.call(tool, {'act_as': actor}));
          expect(error, containsPair('code', -32602));
          expect(error, containsPair('message', 'Unknown dev puppet'));
          expect(error, isNot(contains('data')));
        }
        // A refused call alone is not proof: these IDs are rejected even when
        // the attempted tool does not exist.
        final valid = await createEvidenceActor(enabled, 'valid-inspector');
        expect(
          readToolOutput(await enabled.call(tool, {'act_as': valid.user})),
          containsPair(expected.keys.single, expected.values.single),
        );
      },
    );
  }

  test(
    'overview exposes the same account data as that puppet’s OAuth grant',
    () async {
      final harness = fixture();
      final puppets = DevPuppetPgFixture(harness.oauth.writer);
      final puppet = await addMcpPuppet(puppets, 'overview');
      final data = PeopleReadPgFixture(harness);
      await data.createPhantom(puppet.user, 'Only in this puppet’s map');
      final token = await data.token(puppet.user);
      // The first-day notice describes the grant, not the user. The dev and
      // OAuth grants intentionally have distinct scopes and policies.
      expect(
        await harness.oauth.query(
          "UPDATE public.agent_grant SET created_at = now() - interval '25 hours' "
          'WHERE user_id = @user RETURNING id',
          {'user': puppet.user},
        ),
        hasLength(2),
      );
      final public = readToolOutput(
        await router.production.post(
          'tools/call',
          token: token,
          params: const {'name': overviewTool},
        ),
      );
      expect(public['profile'], containsPair('id', puppet.user));
      expect(public['counts'], containsPair('phantoms', 1));
      expect(
        readToolOutput(
          await router.call(overviewTool, {'act_as': puppet.user}),
        ),
        public,
      );
    },
  );

  test(
    'the Tentura guide receives only the requested topic and language',
    () async {
      final harness = fixture();
      final puppet = await addMcpPuppet(
        DevPuppetPgFixture(harness.oauth.writer),
        'guide',
      );
      await harness.oauth.query('''
CREATE TABLE public.test_mcp_guide_invocation (
  sequence bigint GENERATED ALWAYS AS IDENTITY,
  arguments jsonb NOT NULL
)
''');
      final token = await PeopleReadPgFixture(harness).token(puppet.user);
      final observed = await DevMcpRouterFixture.start(
        registry: 'observe-guide',
      );
      const arguments = {'topic': 'requests', 'lang': 'ru'};

      Future<List<Object?>> receivedArguments() async => [
        for (final row in await harness.oauth.query(
          'SELECT arguments::text FROM public.test_mcp_guide_invocation ORDER BY sequence',
        ))
          jsonDecode(row.single! as String),
      ];

      final public = requireResult(
        await observed.production.post(
          'tools/call',
          token: token,
          params: const {'name': observedGuideTool, 'arguments': arguments},
        ),
      );
      expect(public['isError'], isNot(true));
      expect(
        public['structuredContent'],
        containsPair('markdown', contains('Запрос')),
      );
      expect(await receivedArguments(), [arguments]);

      final developer = requireResult(
        await observed.call(observedGuideTool, {
          ...arguments,
          'act_as': puppet.user,
        }),
      );
      expect(developer, public);
      expect(await receivedArguments(), [arguments, arguments]);
    },
  );

  test(
    'overview without a puppet is invalid params and creates no operation',
    () async {
      final harness = fixture();
      expectMcpError(await router.call(overviewTool, {}), -32602);
      expect(
        await harness.oauth.query('SELECT 1 FROM public.agent_operation'),
        isEmpty,
      );
    },
  );
});

Map<String, Object?> _rpcError(http.Response response) {
  expect(response.statusCode, 200, reason: response.body);
  final envelope = requireJsonMap(jsonDecode(response.body));
  expect(envelope['jsonrpc'], '2.0');
  expect(envelope['id'], probeId);
  expect(envelope, isNot(contains('result')));
  final error = requireJsonMap(envelope['error']);
  expect(error['code'], isA<int>());
  expect(
    error['message'],
    isA<String>().having((text) => text, 'message', isNotEmpty),
  );
  return error;
}
