@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

Future<void> main() {
  final guide = McpTestTool('tentura_test_guide');
  final read = McpTestTool(
    'tentura_test_discussion_read',
    requiredScopes: ['discussions.read'],
  );
  final write = McpTestTool(
    'tentura_test_discussion_write',
    requiredScopes: ['discussions.write'],
    readOnlyHint: false,
    openWorldHint: true,
  );

  return McpPgFixture.register(
    'tools_list',
    (fixture) {
      for (final (label, scopes, visible, hidden) in [
        (
          'lists discussion writes for a grant with only the discussion write scope',
          ['discussions.write'],
          [guide.name, write.name],
          [read.name],
        ),
        (
          'lists discussion reads for a grant with only the discussion read scope',
          ['discussions.read'],
          [guide.name, read.name],
          [write.name],
        ),
        (
          'omits both discussion tools for a grant without discussion scopes',
          ['tentura.read'],
          [guide.name],
          [read.name, write.name],
        ),
      ]) {
        test(label, () async {
          final harness = fixture();
          final token = (await harness.issue(scopes: scopes)).access;
          final names = listedMcpToolNames(
            await listMcpTools(harness.probe, token),
          );
          expect(names, containsAll(visible));
          expect(names.where(hidden.contains), isEmpty);
        });
      }

      test('keeps the tool order across consecutive requests', () async {
        final harness = fixture();
        final token = (await harness.issue(
          scopes: ['discussions.read', 'discussions.write'],
        )).access;
        final first = await listMcpTools(harness.probe, token);
        final second = await listMcpTools(harness.probe, token);
        final names = listedMcpToolNames(first).toList();
        expect(names, containsAll([guide.name, read.name, write.name]));
        expect(listedMcpToolNames(second), orderedEquals(names));
      });

      test(
        'serves the same JSON tool list on both revisions without a session',
        () async {
          final harness = fixture();
          final token = (await harness.issue(
            scopes: ['discussions.read', 'discussions.write'],
          )).access;
          final legacy = await listMcpTools(harness.probe, token);
          final current = await listMcpTools(
            harness.probe,
            token,
            revision: '2026-07-28',
          );
          for (final response in [legacy, current]) {
            expect(
              response.headers['content-type'],
              startsWith('application/json'),
            );
            expect(response.headers, isNot(contains('mcp-session-id')));
          }
          final tools = listedMcpTools(legacy);
          expect(
            tools.map((tool) => tool['name']),
            containsAll([guide.name, read.name, write.name]),
          );
          expect(listedMcpTools(current), tools);
        },
      );
    },
    requestContext: mcpRegistryContext(tools: [guide, read, write]),
  );
}
