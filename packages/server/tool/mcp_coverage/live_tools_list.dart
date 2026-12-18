/// Records what the production `/mcp` tools/list advertises under each grant
/// the authorization server issues: every scope, and each scope alone.
///
/// Run by `tool/check_mcp_coverage.dart` through `dart test`, because the
/// disposable Postgres and OAuth fixtures need a test zone. Writes
/// `{grant: {revision: [tool names]}}` as JSON to `$MCP_COVERAGE_TOOLS_OUT`.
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
      for (final grant in ['full', ...authorizeScopes]) {
        final scopes = grant == 'full' ? authorizeScopes : [grant];
        final token = (await harness.issue(scopes: scopes)).access;
        listed[grant] = {
          for (final revision in [legacyRevision, currentRevision])
            revision: [
              ...listedMcpToolNames(
                await listMcpTools(harness.probe, token, revision: revision),
              ).cast<String>(),
            ]..sort(),
        };
      }
      File(out!).writeAsStringSync(jsonEncode(listed));
    });
  });
}
