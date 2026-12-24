@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../conformance/dart_mcp_peer_pg_test.dart' as dart_mcp_peer;
import '../conformance/mcp_dart_peer_pg_test.dart' as mcp_dart_peer;
import '../mcp/agent_guide_files_test.dart' as guides;
import '../mcp/mcp_agent_guide_pg_test.dart' as guide_transport;
import '../mcp/mcp_coverage_inventory_pg_test.dart' as live_inventory;
import '../mcp/mcp_coverage_inventory_test.dart' as inventory;
import '../mcp/mcp_parity_ci_pg_test.dart' as parity;
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_request_state_pg_test.dart' as request_state;
import '../mcp/mcp_residual_inventory_test.dart' as residual;
import '../mcp/mcp_scope_challenge_pg_test.dart' as scopes;
import '../requests/mcp_request_close_confirm_id_pg_test.dart' as close;

Future<void> main() async {
  residual.main();
  inventory.main();
  guides.main();
  test(
    'the documented checkout audit reports no problems',
    parity.expectCheckoutAudit,
    timeout: const Timeout(Duration(minutes: 5)),
  );
  test(
    'earlier payloads and fields are still accepted and advertised',
    parity.expectLegacyPayloadContract,
  );
  await McpPgFixture.register('z01 replay', (fixture) {
    test(
      'recorded legacy calls dispatch and refuse only with declared codes',
      () => parity.expectLegacyCalls(fixture()),
      timeout: const Timeout(Duration(minutes: 6)),
    );
  }, beforeStart: parity.installLegacyCallStorage);
  await live_inventory.main();
  await request_state.main();
  await close.main();
  await guide_transport.main();
  await scopes.main();
  await mcp_dart_peer.main();
  await dart_mcp_peer.main();
}
