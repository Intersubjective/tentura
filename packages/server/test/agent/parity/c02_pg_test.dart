@Tags(['pg', 'repo-files', 'multi-connection'])
library;

import 'package:test/test.dart';

import '../discussion/mcp_discussion_act_baton_pg_test.dart' as actions;
import '../discussion/mcp_discussion_baton_denial_pg_test.dart' as denial;
import '../discussion/mcp_discussion_baton_lifecycle_pg_test.dart' as lifecycle;
import '../discussion/mcp_discussion_baton_links_pg_test.dart' as links;
import '../discussion/mcp_discussion_baton_pair_pg_test.dart' as together;
import '../discussion/mcp_discussion_legacy_payloads_pg_test.dart' as legacy;
import '../mcp/mcp_discussion_baton_inventory_test.dart' as inventory;

Future<void> main() async {
  await inventory.main();
  await lifecycle.main();
  await actions.main();
  await together.main();
  await denial.main();
  await links.main();
  await legacy.registerLegacyBatons();
}
