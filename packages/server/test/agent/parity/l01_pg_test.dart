@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_plan_inventory_test.dart' as inventory;
import '../mcp/mcp_plan_obligations_pg_test.dart' as obligations;
import '../requests/mcp_plan_denial_pg_test.dart' as denial;
import '../requests/mcp_plan_history_pg_test.dart' as history;
import '../requests/mcp_plan_links_pg_test.dart' as links;
import '../requests/mcp_plan_read_pg_test.dart' as reads;

Future<void> main() async {
  await inventory.main();
  await reads.main();
  await obligations.main();
  await history.main();
  await links.main();
  await denial.main();
}
