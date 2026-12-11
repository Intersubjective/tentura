@Tags(['pg'])
@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import '../mcp/mcp_transport_fixture.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';

Future<void> main() => DevPuppetPgFixture.register('mcp_routes', (_) {
  test(
    'the Blocked fixture is reachable only when developer MCP is enabled',
    () async {
      const tool = 'dev_participant_blocked';
      final disabled = await DevMcpRouterFixture.start(enabled: 'false');
      expect((await disabled.post('tools/list')).statusCode, 404);
      final response = await disabled.call(tool, const {
        'act_as': 'UqaAuthor0001',
        'request_id': 'BqaRequest001',
        'user_id': 'UqaHelper0001',
      });
      expect(response.statusCode, 404, reason: response.body);

      final enabled = await DevMcpRouterFixture.start();
      expect(
        listedMcpToolNames(await enabled.post('tools/list')),
        contains(tool),
      );
    },
  );

  test(
    'a 32-character bearer enables MCP without either QA login flag',
    () async {
      expect(devMcpToken, hasLength(32));
      final router = await DevMcpRouterFixture.start();
      expectDevMcpInitialized(await router.initialize());
      expect(router.startupErrors.where(_namesDevMcp), isEmpty);
    },
  );

  test(
    'an unset enable flag hides MCP without logging a startup error',
    () async {
      final disabled = await DevMcpRouterFixture.start(enabled: null);
      expect((await disabled.initialize()).statusCode, 404);
      expect(disabled.startupErrors.where(_namesDevMcp), isEmpty);

      final enabled = await DevMcpRouterFixture.start();
      expectDevMcpInitialized(await enabled.initialize());
    },
  );

  for (final (label, environment, token) in [
    ('in production', 'prod', devMcpToken),
    ('with a 31-character bearer', 'dev', devMcpToken.substring(0, 31)),
    ('with an unset DEV_MCP_TOKEN', 'dev', null),
  ]) {
    test('logs an error and hides enabled developer MCP $label', () async {
      final router = await DevMcpRouterFixture.start(
        environment: environment,
        token: token,
      );
      final response = await router.initialize(token: token);
      expect(response.statusCode, 404, reason: response.body);
      if (token == null) {
        final withBearer = await router.initialize();
        expect(withBearer.statusCode, 404, reason: withBearer.body);
      }
      expect(
        router.startupErrors.where(_namesDevMcp),
        hasLength(1),
        reason: 'Expected one error naming DEV_MCP during startup $label',
      );
    });
  }
});

bool _namesDevMcp(String record) => record.contains('DEV_MCP');
