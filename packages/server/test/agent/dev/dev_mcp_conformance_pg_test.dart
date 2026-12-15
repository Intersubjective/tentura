@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/checks.dart';
import '../../../tool/mcp_conformance/probe.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';
import 'dev_user_tools_test_support.dart';

Future<void> main() => DevPuppetPgFixture.register('conformance', (_) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start();
  });

  test('passes S2 wire conformance with the QA bearer', () async {
    final checks = devConformanceChecks(
      McpProbe(router.client, router.url, path: devMcpPath),
      token: devMcpToken,
      readableToolName: devUsersListTool,
    );
    for (final check in checks.values) {
      await check().timeout(const Duration(seconds: 10));
    }
  });
});
