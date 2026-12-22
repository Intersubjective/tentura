@Tags(['pg', 'repo-files', 'multi-connection'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_plan_edit_inventory_test.dart' as inventory;
import '../requests/mcp_plan_conflict_pg_test.dart' as conflict;
import '../requests/mcp_plan_execute_pg_test.dart' as execute;
import '../requests/mcp_plan_replay_pg_test.dart' as replay;
import '../requests/mcp_plan_restore_pg_test.dart' as restore;
import '../requests/mcp_plan_save_pg_test.dart' as save;
import '../requests/mcp_plan_step_links_pg_test.dart' as links;
import '../requests/mcp_plan_write_denial_pg_test.dart' as denial;

Future<void> main() async {
  await inventory.main();
  await save.main();
  await conflict.main();
  await execute.main();
  await restore.main();
  await links.main();
  await denial.main();
  await replay.main();
}
