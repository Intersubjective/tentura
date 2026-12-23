@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../attention/agent_attention_outstanding_pg_test.dart' as outstanding;
import '../attention/agent_attention_targets_pg_test.dart' as attention;
import '../attention/mcp_activity_invalidation_pg_test.dart' as invalidation;
import '../attention/mcp_activity_offers_pg_test.dart' as offers;
import '../grants/agent_grants_pg_fixture.dart' show registerGrantTests;
import '../mcp/mcp_activity_inventory_test.dart' as inventory;
import '../mcp/mcp_activity_state_pg_test.dart' as state;
import '../mcp/mcp_plan_obligations_pg_test.dart' as obligations;
import '../mcp/mcp_request_state_pg_test.dart' as request_state;
import '../requests/mcp_activity_access_loss_pg_test.dart' as access;
import '../requests/mcp_activity_paging_pg_test.dart' as paging;
import '../requests/mcp_my_work_pg_test.dart' as work;
import '../requests/mcp_request_activity_pg_test.dart' as activity;
import '../requests/mcp_request_activity_receipts_pg_test.dart' as receipts;

Future<void> main() async {
  await registerGrantTests('activity_expansions', (fixture) {
    outstanding.registerAdmissionObligations(fixture);
    request_state.registerActivityDiscovery(fixture);
    obligations.registerActivityObligations(fixture);
  });
  await attention.main();
  await activity.main();
  await receipts.main();
  await work.main();
  await offers.main();
  await state.main();
  await paging.main();
  await access.main();
  await invalidation.main();
  await inventory.main();
}
