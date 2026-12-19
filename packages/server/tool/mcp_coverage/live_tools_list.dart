/// Records what the production `/mcp` tools/list advertises under each grant
/// the authorization server issues: every scope, and each scope alone.
///
/// Run by `tool/check_mcp_coverage.dart` through `dart test`, because the
/// disposable Postgres and OAuth fixtures need a test zone. Writes
/// `{"listed": {grant: {revision: [tool names]}}, "legacySchemas": {name:
/// {"inputSchema": .., "outputSchema": ..}}, "advertised": {name:
/// {"annotations": .., "scopes": [..]}}}` as JSON to
/// `$MCP_COVERAGE_TOOLS_OUT`; the schemas are the full grant's tools/list at
/// the legacy protocol revision, the annotations and security scopes its
/// tools/list at the current revision.
@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../../test/agent/authorize/oauth_authorize_pg_fixture.dart';
import '../../test/agent/mcp/mcp_pg_fixture.dart';
import '../../test/agent/mcp/mcp_transport_fixture.dart';
import '../mcp_conformance/probe.dart';

Future<void> main() {
  final out = Platform.environment['MCP_COVERAGE_TOOLS_OUT'];
  // No test registrations or developer principal: the normal /mcp route.
  return McpPgFixture.register('coverage', (fixture) {
    test('records tools/list per grant and protocol revision', () async {
      expect(out, isNotNull, reason: 'Set MCP_COVERAGE_TOOLS_OUT');
      final harness = fixture();
      final listed = <String, Map<String, List<String>>>{};
      final legacySchemas = <String, Map<String, Object?>>{};
      final advertised = <String, Map<String, Object?>>{};
      for (final grant in ['full', ...authorizeScopes]) {
        final scopes = grant == 'full' ? authorizeScopes : [grant];
        final token = (await harness.issue(scopes: scopes)).access;
        listed[grant] = {};
        for (final revision in [legacyRevision, currentRevision]) {
          final tools = listedMcpTools(
            await listMcpTools(harness.probe, token, revision: revision),
          );
          listed[grant]![revision] = [
            for (final tool in tools) tool['name']! as String,
          ]..sort();
          if (grant == 'full' && revision == currentRevision) {
            for (final tool in tools) {
              advertised[tool['name']! as String] = {
                'annotations': tool['annotations'],
                'scopes': switch (tool['securitySchemes']) {
                  [{'scopes': final List<Object?> scopes}] => scopes,
                  _ => const <Object?>[],
                },
              };
            }
          }
          if (grant == 'full' && revision == legacyRevision) {
            for (final tool in tools) {
              legacySchemas[tool['name']! as String] = {
                'inputSchema': tool['inputSchema'],
                'outputSchema': tool['outputSchema'],
              };
            }
          }
        }
      }
      File(out!).writeAsStringSync(
        jsonEncode({
          'listed': listed,
          'legacySchemas': legacySchemas,
          'advertised': advertised,
        }),
      );
    });
  });
}
