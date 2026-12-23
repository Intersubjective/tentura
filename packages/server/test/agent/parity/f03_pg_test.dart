@Tags(['pg', 'multi-connection', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_fact_copy_save_inventory_test.dart' as inventory;
import '../requests/mcp_fact_copy_attachment_pg_test.dart' as attachments;
import '../requests/mcp_fact_copy_denial_pg_test.dart' as denials;
import '../requests/mcp_fact_copy_history_pg_test.dart' as history;
import '../requests/mcp_fact_copy_pg_test.dart' as destinations;
import '../requests/mcp_fact_copy_race_pg_test.dart' as races;
import '../requests/mcp_fact_copy_safety_pg_test.dart' as outward;
import '../requests/mcp_fact_save_pg_test.dart' as saves;
import '../requests/mcp_fact_save_safety_pg_test.dart' as privacy;
import '../requests/mcp_facts_saved_access_loss_pg_test.dart' as access;
import '../requests/mcp_facts_saved_pg_test.dart' as listing;

Future<void> main() async {
  await inventory.main();
  await saves.main();
  await privacy.main();
  await listing.main();
  await access.main();
  await destinations.main();
  await history.main();
  await races.main();
  await attachments.main();
  await denials.main();
  await outward.main();
}
