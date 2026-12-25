import 'dart:async';
import 'dart:isolate';

import 'package:clock/clock.dart';
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/mcp/mcp_registry.dart';
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart';
import 'package:tentura_server/env.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../client/agent_client_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';

const shareTool = 'request_forward';
const removeTool = 'test_remove_person';
const privateTool = 'test_save_private_note';
const readTool = 'test_read_profile';

typedef BudgetGrant = ({String id, String token});

final class AgentBudgetPgFixture {
  AgentBudgetPgFixture(this.oauth);

  final OAuthAuthorizeFixture oauth;
  late McpProbe _probe;
  DateTime now = DateTime.utc(2026, 1, 15, 12);
  Future<void> Function()? beforeShare;

  static Future<void> register(
    String name,
    void Function(AgentBudgetPgFixture Function()) tests, {
    int connections = 1,
  }) async {
    final target = DisposablePgTarget.fromNamedEnvironment(
      envVarName: 'TENTURA_AGENT_BUDGET_${name.toUpperCase()}_TEST_DB',
      defaultNamePrefix: 'tentura_test_agent_budget_$name',
    );
    final skip = await pgSkipReason(target);
    if (skip != null) {
      test('Postgres unavailable', () {}, skip: skip);
      return;
    }
    late AgentBudgetPgFixture fixture;
    setUpAll(() async {
      final oauth = await startTokenFixture(
        target,
        maxConnectionCount: connections,
      );
      await oauth.query('''
CREATE TABLE public.test_agent_budget_effect (tool text NOT NULL)
''');
      fixture = AgentBudgetPgFixture(oauth);
    });
    setUp(() async {
      await fixture.oauth.reset();
      await fixture.oauth.query('DELETE FROM public.test_agent_budget_effect');
      fixture
        ..now = DateTime.utc(2026, 1, 15, 12)
        ..beforeShare = null
        .._probe = fixture._newProbe();
    });
    tests(() => fixture);
  }

  Future<BudgetGrant> issue({String? budget = '200'}) async {
    final browser = await oauth.session();
    final consent = await oauth.consent(browser);
    final response = await oauth.api(
      Request(
        'POST',
        Uri.parse(oauth.origin).resolve('/oauth/authorize/decision'),
        headers: {
          'content-type': 'application/x-www-form-urlencoded',
          'cookie': browser.cookie,
          'origin': oauth.origin,
        },
        body: Uri(
          queryParameters: {
            'tx': consent.tx,
            'csrf': consent.csrf,
            'decision': 'approve',
            'scope': [...tokenScopes, 'requests.write'].join(' '),
            'confirm_mode': 'none',
            'admission_mode': 'any',
            'daily_outward_budget': ?budget,
          },
        ).query,
      ),
    );
    final omission = budget == null
        ? 'Consent should use the default when daily_outward_budget is omitted. '
        : '';
    expect(
      response.statusCode,
      302,
      reason: '$omission${await response.readAsString()}',
    );
    final code = Uri.parse(
      response.headers['location']!,
    ).queryParameters['code'];
    expect(code, isNotEmpty);
    final tokens = await expectIssuedTokens(await oauth.redeem(code!));
    final lookup = await oauth.lookupAccess(tokens.access);
    final consentGrant = lookup!.grant.consent;
    if (budget == null) expect(consentGrant.policy.dailyOutwardBudget, 200);
    return (id: consentGrant.id, token: tokens.access);
  }

  Future<List<Map<String, Object?>>> readsOnIndependentServer(
    BudgetGrant grant,
    int calls,
  ) => _readFromSecondIsolate(getIt<Env>(), grant, now, calls);

  Future<bool> hasBudgetStorage() async {
    final rows = await oauth.query(
      "SELECT to_regclass('public.agent_budget_usage') IS NOT NULL",
    );
    return rows.single.single! as bool;
  }

  Future<void> holdBudgetStorage(
    Future<void> Function(TxSession transaction) action,
  ) => oauth.writer.runTx((transaction) async {
    await transaction.execute(
      'LOCK TABLE public.agent_budget_usage IN ACCESS EXCLUSIVE MODE',
    );
    await action(transaction);
  });

  McpProbe _newProbe() => createMcpProbe(
    oauth.api,
    Uri.parse(oauth.origin),
    requestContext: {
      ...mcpRegistryContext(),
      'tentura.test.mcpTools': <String, McpTool>{
        shareTool: _tool(
          'Forward request',
          scope: 'requests.write',
          openWorld: true,
          invoke: (args) async {
            final recipients = (args['recipient_ids']! as List<Object?>)
                .cast<String>();
            final skipped =
                (args['skip_recipient_ids'] as List<Object?>?)
                    ?.cast<String>() ??
                const [];
            await beforeShare?.call();
            final performed = recipients.where((id) => !skipped.contains(id));
            await _effect(shareTool, performed.length);
            return {'performed_count': performed.length};
          },
        ),
        removeTool: _tool(
          'Remove person',
          destructive: true,
          invoke: (_) async {
            await _effect(removeTool, 1);
            return {'performed_count': 1};
          },
        ),
        privateTool: _tool(
          'Save private note',
          invoke: (_) async {
            await _effect(privateTool, 1);
            return {'performed_count': 1};
          },
        ),
        readTool: _profileTool.entry,
      },
    },
  );

  McpTool _tool(
    String title, {
    required FutureOr<Map<String, Object?>> Function(Map<String, Object?>)
    invoke,
    String scope = 'people.write',
    bool openWorld = false,
    bool destructive = false,
  }) => (
    title: title,
    requiredScopes: [scope],
    readOnlyHint: false,
    openWorldHint: openWorld,
    destructiveHint: destructive,
    inputSchema: const {'type': 'object'},
    outputSchema: const {'type': 'object'},
    invoke: invoke,
  );

  Future<void> _effect(String tool, int count) async {
    await getIt<TenturaDb>().customStatement(
      'INSERT INTO public.test_agent_budget_effect (tool) '
      r'SELECT $1 FROM generate_series(1, $2::int)',
      [tool, count],
    );
  }

  Future<int> effects(String tool) async {
    final result = await oauth.query(
      'SELECT count(*) FROM public.test_agent_budget_effect WHERE tool = @tool',
      {'tool': tool},
    );
    return result.single.single! as int;
  }

  Future<Map<String, int>> usage(BudgetGrant grant) async {
    final db = getIt<TenturaDb>();
    final table = await db
        .customSelect(
          "SELECT to_regclass('public.agent_budget_usage')::text AS name",
        )
        .getSingle();
    if (table.readNullable<String>('name') == null) return {};
    final result = await db
        .customSelect(
          'SELECT utc_day::text AS day, units FROM public.agent_budget_usage '
          r'WHERE grant_id = $1::uuid',
          variables: [Variable(grant.id)],
        )
        .get();
    return {
      for (final row in result) row.read<String>('day'): row.read<int>('units'),
    };
  }

  Future<Map<String, Object?>> share(
    BudgetGrant grant,
    int recipients, {
    int skip = 0,
    int offset = 0,
    Map<String, Object?> extra = const {},
  }) {
    final ids = List.generate(
      recipients,
      (index) => 'person-${offset + index}',
    );
    return call(
      grant,
      shareTool,
      arguments: {
        ...extra,
        'recipient_ids': ids,
        if (skip > 0) 'skip_recipient_ids': ids.take(skip).toList(),
      },
    );
  }

  Future<Map<String, Object?>> call(
    BudgetGrant grant,
    String tool, {
    Map<String, Object?> arguments = const {},
  }) => _callTool(_probe, now, grant, tool, arguments);
}

final _profileTool = McpTestTool(
  readTool,
  title: 'Read profile',
  requiredScopes: const ['tentura.read'],
  run: (_) => {'profile': 'test-profile'},
);

Future<Map<String, Object?>> _callTool(
  McpProbe probe,
  DateTime now,
  BudgetGrant grant,
  String tool,
  Map<String, Object?> arguments,
) async {
  final response = await withClock(
    Clock.fixed(now),
    () => probe.post(
      'tools/call',
      token: grant.token,
      revision: '2025-11-25',
      params: {'name': tool, 'arguments': arguments},
    ),
  ).timeout(const Duration(seconds: 40));
  return requireResult(response);
}

Future<List<Map<String, Object?>>> _readFromSecondIsolate(
  Env database,
  BudgetGrant grant,
  DateTime now,
  int calls,
) => Isolate.run(() async {
  // DI creates several wrappers over this isolate's independent pool.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  await configureAgentClientTestDependencies(
    database,
    maxConnectionCount: 1,
    oauthPreloadEnabled: false,
  );
  try {
    final router = await getIt.getAsync<RootRouter>();
    final probe = createMcpProbe(
      router.routeHandler(),
      agentClientTestOrigin,
      requestContext: mcpRegistryContext(tools: [_profileTool]),
      closeAfterTest: false,
    );
    try {
      return [
        for (var call = 0; call < calls; call++)
          await _callTool(probe, now, grant, readTool, const {}),
      ];
    } finally {
      probe.client.close();
    }
  } finally {
    await getIt.reset();
  }
}).timeout(const Duration(seconds: 45));

void expectPerformed(Map<String, Object?> result, int count) {
  expect(result['isError'], isNot(true), reason: '$result');
  expect(result['structuredContent'], containsPair('performed_count', count));
}

void expectProfile(Map<String, Object?> result) {
  expect(result['isError'], isNot(true), reason: '$result');
  expect(result['structuredContent'], containsPair('profile', 'test-profile'));
}

int expectRateLimited(Map<String, Object?> result, Matcher retry) {
  expect(result['isError'], isTrue, reason: 'Expected rate limit, got $result');
  final details = toolErrorDetails(result);
  expect(details['code'], 'rate_limited');
  expect(details['retry_after_seconds'], allOf(isA<int>(), retry));
  return details['retry_after_seconds']! as int;
}
