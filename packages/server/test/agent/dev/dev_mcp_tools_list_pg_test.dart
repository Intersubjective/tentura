@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import '../mcp/mcp_people_read_pg_fixture.dart' show overviewTool;
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'dev_mcp_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('dev_discovery', (fixture) {
  test(
    'developer schemas require a puppet and public discovery omits dev tools',
    () async {
      final router = await DevMcpRouterFixture.start();
      final token = (await fixture().issue(scopes: authorizeScopes)).access;
      final publicTools = listedMcpTools(
        await listMcpTools(router.production, token),
      );
      final publicNames = publicTools.map((tool) => tool['name']! as String);
      expect(publicNames, contains(overviewTool));
      expect(publicNames.where((name) => name.startsWith('dev_')), isEmpty);

      final developerTools = listedMcpTools(await router.post('tools/list'));
      final agentTools = developerTools.where(
        (tool) => !(tool['name']! as String).startsWith('dev_'),
      );
      expect(
        agentTools.map((tool) => tool['name']),
        unorderedEquals(publicNames),
      );
      for (final tool in agentTools) {
        final schema = requireJsonMap(tool['inputSchema']);
        expect(
          schema['required'],
          contains('act_as'),
          reason: '${tool['name']}',
        );
        expect(
          schema['properties'],
          containsPair('act_as', containsPair('type', 'string')),
          reason: '${tool['name']} must describe the puppet id in its schema',
        );
      }
    },
  );
});
