import 'dart:convert';

// Use the same clock as fake_async without faking timers used by PostgreSQL.
import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/mcp/mcp_registry.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const legacyMcp = '2025-11-25';
const currentMcp = '2026-07-28';
const formElicitation = {
  'elicitation': {'form': <String, Object?>{}},
};
const negativeTool = 'test_remove_contact';
const otherNegativeTool = 'test_block_contact';
const outwardTool = 'test_send_invitation';
const contact = 'Robin';
const operationId = 'contact-operation';

typedef ConfirmationGrant = ({String id, String token});

final class ConfirmationPgFixture {
  ConfirmationPgFixture(this.oauth, {this.outwardTextFields = const {}}) {
    probe = newProbe(oauth);
  }

  final Map<String, String> outwardTextFields;
  OAuthAuthorizeFixture oauth;
  late McpProbe probe;
  DateTime? _fixedNow;

  /// The time [call] runs at: the real time, until a test sets another one.
  /// Reads through other fixtures run at the real time, and the burst limit
  /// refuses a call from an earlier minute than the grant's last one, so a
  /// clock frozen by default would fail a test that crosses a minute boundary.
  DateTime get now => _fixedNow ?? DateTime.now();
  set now(DateTime value) => _fixedNow = value;

  int toolInvocations = 0;
  void Function()? beforeOutwardEffect;

  static Future<void> register(
    String name,
    void Function(ConfirmationPgFixture Function()) tests, {
    int connections = 1,
    String? contactMatchHmacKeys,
    Map<String, String> outwardTextFields = const {},
    // Scope the suite to its own group, so several suites can share one
    // entrypoint (a parity regression file) without sharing setUpAll.
    bool grouped = false,
  }) async {
    final target = DisposablePgTarget.fromNamedEnvironment(
      envVarName: 'TENTURA_MCP_CONFIRM_${name.toUpperCase()}_TEST_DB',
      defaultNamePrefix: 'tentura_test_mcp_confirm_$name',
    );
    final skip = await pgSkipReason(target);
    if (skip != null) {
      test('Postgres unavailable', () {}, skip: skip);
      return;
    }
    void declare() {
      late ConfirmationPgFixture fixture;
      setUpAll(() async {
        final oauth = await startTokenFixture(
          target,
          maxConnectionCount: connections,
          contactMatchHmacKeys: contactMatchHmacKeys,
        );
        await oauth.query('''
CREATE TABLE public.test_mcp_confirmation_effect (
  tool text NOT NULL,
  contact text NOT NULL
)
''');
        fixture = ConfirmationPgFixture(
          oauth,
          outwardTextFields: outwardTextFields,
        );
      });
      setUp(() async {
        await fixture.oauth.reset();
        await fixture.oauth.query(
          'DELETE FROM public.test_mcp_confirmation_effect',
        );
        fixture
          ..toolInvocations = 0
          ..beforeOutwardEffect = null
          .._fixedNow = null;
      });
      tests(() => fixture);
    }

    if (grouped) {
      group(name, declare);
    } else {
      declare();
    }
  }

  Future<void> restartApi() async {
    oauth = await oauth.restartApi();
    probe = newProbe(oauth);
  }

  McpProbe newProbe(
    OAuthAuthorizeFixture instance, {
    Future<void>? beforeEffect,
  }) => createMcpProbe(
    instance.api,
    Uri.parse(instance.origin),
    requestContext: registryContext(
      outwardTextFields: outwardTextFields,
      recordEffect: (name, text) async {
        toolInvocations++;
        if (beforeEffect != null) await beforeEffect;
        if (name == outwardTool) beforeOutwardEffect?.call();
        await oauth.query(
          'INSERT INTO public.test_mcp_confirmation_effect (tool, contact) '
          'VALUES (@tool, @contact)',
          {'tool': name, 'contact': text},
        );
      },
    ),
  );

  static Map<String, Object> registryContext({
    required Future<void> Function(String tool, Object? text) recordEffect,
    Map<String, String> outwardTextFields = const {},
  }) {
    McpTool tool(
      String name,
      String title, {
      required bool negative,
      String textField = 'contact',
    }) => (
      title: title,
      requiredScopes: const ['people.write'],
      readOnlyHint: false,
      openWorldHint: true,
      destructiveHint: negative,
      inputSchema: {
        'type': 'object',
        'properties': {
          textField: const {'type': 'string'},
        },
        'required': [textField],
      },
      outputSchema: const {
        'type': 'object',
        'properties': {
          'performed_count': {'type': 'integer'},
        },
        'required': ['performed_count'],
      },
      invoke: (args) async {
        await recordEffect(name, args[textField]);
        return {'performed_count': 1};
      },
    );

    return {
      ...mcpRegistryContext(),
      'tentura.test.mcpTools': <String, McpTool>{
        negativeTool: tool(negativeTool, 'Remove contact', negative: true),
        otherNegativeTool: tool(
          otherNegativeTool,
          'Block contact',
          negative: true,
        ),
        outwardTool: tool(outwardTool, 'Send invitation', negative: false),
        for (final MapEntry(key: name, value: field)
            in outwardTextFields.entries)
          name: tool(
            name,
            'Send outward text',
            negative: false,
            textField: field,
          ),
      },
    };
  }

  Future<ConfirmationGrant> issue({
    AgentConfirmMode mode = AgentConfirmMode.negativeOnly,
    String state = 'confirmation-grant',
    List<String> scopes = tokenScopes,
  }) async {
    final browser = await oauth.session();
    final consent = await oauth.consent(browser, state: state);
    final response = await oauth.decide(
      tx: consent.tx,
      session: browser,
      csrf: consent.csrf,
      scopes: scopes,
      originHeader: oauth.origin,
    );
    expect(response.statusCode, 302, reason: await response.readAsString());
    final code = Uri.parse(
      response.headers['location']!,
    ).queryParameters['code'];
    expect(code, isNotNull);
    final issued = await expectIssuedTokens(await oauth.redeem(code!));
    final lookup = await oauth.lookupAccess(issued.access);
    expect(lookup, isNotNull);
    final grant = (id: lookup!.grant.consent.id, token: issued.access);
    await setMode(grant, mode);
    return grant;
  }

  Future<void> setMode(ConfirmationGrant grant, AgentConfirmMode mode) async {
    final result = await oauth.query(
      '''
UPDATE public.agent_grant
SET policy = jsonb_set(policy, '{confirm_mode}', to_jsonb(@mode::text))
WHERE id = @grant::uuid
RETURNING policy->>'confirm_mode'
''',
      {'grant': grant.id, 'mode': mode.value},
    );
    expect(result.single.single, mode.value);
  }

  Future<http.Response> call(
    ConfirmationGrant grant, {
    McpProbe? via,
    String revision = legacyMcp,
    String tool = negativeTool,
    String? id = operationId,
    String target = contact,
    Map<String, Object?>? arguments,
    bool? confirm,
    Map<String, Object?>? capabilities,
    Map<String, Object?> meta = const {},
    String? requestState,
    Map<String, Object?>? inputResponses,
    String rpcId = 'mcp-probe',
  }) {
    final client = via ?? probe;
    final instant = now;
    return withClock(
      Clock.fixed(instant),
      () => client.client.post(
        client.baseUrl.resolve('/mcp'),
        headers: {
          'authorization': 'Bearer ${grant.token}',
          'content-type': 'application/json',
          'accept': 'application/json, text/event-stream',
          'mcp-protocol-version': revision,
          if (revision == currentMcp) 'mcp-method': 'tools/call',
          if (revision == currentMcp) 'mcp-name': tool,
        },
        body: jsonEncode({
          'jsonrpc': '2.0',
          'id': rpcId,
          'method': 'tools/call',
          'params': {
            'name': tool,
            'arguments': {
              ...(arguments ?? {'contact': target}),
              'operation_id': ?id,
              'confirm': ?confirm,
            },
            if (revision == currentMcp || meta.isNotEmpty)
              '_meta': {
                if (revision == currentMcp) ...{
                  'io.modelcontextprotocol/protocolVersion': revision,
                  'io.modelcontextprotocol/clientCapabilities':
                      capabilities ?? <String, Object?>{},
                },
                ...meta,
              },
            'requestState': ?requestState,
            'inputResponses': ?inputResponses,
          },
        }),
      ),
    ).timeout(const Duration(seconds: 20));
  }

  Future<List<List<Object?>>> effects() async => [
    for (final row in await oauth.query(
      'SELECT tool, contact FROM public.test_mcp_confirmation_effect '
      'ORDER BY tool, contact',
    ))
      [row[0], row[1]],
  ];

  Future<Result> operations(
    ConfirmationGrant grant,
    String tool,
  ) => oauth.query(
    '''
SELECT operation_id, state, confirmation_path, args_hash::text, created_at,
       (to_jsonb(operation)->>'expires_at')::timestamptz
FROM public.agent_operation AS operation
WHERE grant_id = @grant::uuid AND tool = @tool
''',
    {'grant': grant.id, 'tool': tool},
  );

  Future<String> expectPending(
    ConfirmationGrant grant,
    String id,
    String path, {
    String tool = negativeTool,
  }) async {
    final row = (await operations(grant, tool)).singleWhere(
      (row) => row[0] == id,
      orElse: () => fail('Expected a durable confirmation row for $tool / $id'),
    );
    expect(row[1], 'awaiting_confirmation');
    expect(row[2], path);
    final createdAt = row[4]! as DateTime;
    expect(
      row[5],
      createdAt.add(const Duration(minutes: 10)),
      reason: 'The pending row must expire ten minutes after creation',
    );
    return row[3]! as String;
  }
}

const performed = {'performed_count': 1};

Map<String, Object?> confirmationResult(
  http.Response response, {
  String rpcId = 'mcp-probe',
}) {
  expect(response.statusCode, 200, reason: response.body);
  expect(response.headers['content-type'], startsWith('application/json'));
  final envelope = requireJsonMap(jsonDecode(response.body));
  expect(envelope.keys, unorderedEquals(['jsonrpc', 'id', 'result']));
  expect(envelope['jsonrpc'], '2.0');
  expect(envelope['id'], rpcId);
  return requireJsonMap(envelope['result']);
}

Map<String, Object?> requireJsonMap(Object? value) {
  expect(value, isA<Map<String, Object?>>());
  return value! as Map<String, Object?>;
}

final humanSummary = isA<String>().having(
  (value) => value,
  'human-readable text',
  matches(RegExp(r'[A-Za-z]{2,}\s+[A-Za-z]{2,}')),
);

Map<String, Object?> toolErrorDetails(Map<String, Object?> result) {
  final structured = result['structuredContent'];
  if (structured is Map<String, Object?>) return structured;
  expect(structured, isNull, reason: 'tool errors omit structuredContent');
  final content = result['content'];
  expect(content, isA<List<Object?>>());
  final entries = content! as List;
  expect(entries, isNotEmpty);
  final text = (entries.first as Map)['text'];
  expect(text, isA<String>());
  return jsonDecode(text! as String) as Map<String, Object?>;
}

String expectConfirmationRequired(
  http.Response response, {
  String rpcId = 'mcp-probe',
}) {
  final result = confirmationResult(response, rpcId: rpcId);
  expect(result['isError'], isTrue, reason: response.body);
  final details = toolErrorDetails(result);
  expect(details, containsPair('code', 'confirmation_required'));
  expect(result, isNot(contains('inputRequests')));
  expect(response.body, isNot(contains('elicitation/create')));
  expect(details['summary'], humanSummary);
  expect(
    details['operation_id'],
    isA<String>().having((id) => id, 'id', isNotEmpty),
  );
  return details['operation_id']! as String;
}

void expectConfirmationRefused(
  http.Response response, {
  String rpcId = 'mcp-probe',
}) {
  final result = confirmationResult(response, rpcId: rpcId);
  expect(result['isError'], isTrue, reason: 'Expected a tool-call error');
  expect(
    toolErrorDetails(result)['code'],
    'confirmation_refused',
    reason: response.body,
  );
}

void expectEffectResult(http.Response response, {String rpcId = 'mcp-probe'}) {
  final result = confirmationResult(response, rpcId: rpcId);
  expect(result['isError'], isNot(true));
  expect(result['structuredContent'], performed);
}
