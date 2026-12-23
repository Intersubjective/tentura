@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../attention/mcp_activity_convergence_pg_test.dart' as convergence;
import '../attention/mcp_attention_clear_pg_test.dart' as clearing;
import '../attention/mcp_attention_denials_pg_test.dart' as denials;
import '../attention/mcp_attention_dismiss_pg_test.dart' as dismissal;
import '../attention/mcp_attention_marks_pg_test.dart' as marks;
import '../attention/mcp_attention_reconcile_pg_test.dart' as reconcile;
import '../attention/mcp_attention_settle_pg_test.dart' as settlement;
import '../mcp/mcp_reconcile_inventory_test.dart' as inventory;
import '../requests/mcp_inbox_status_pg_test.dart' as inbox;
import '../requests/mcp_inbox_tombstone_pg_test.dart' as tombstones;
import '../requests/mcp_offer_accepted_dismissal_pg_test.dart' as accepted;

Future<void> main() async {
  await marks.main();
  await settlement.main();
  await clearing.main();
  await dismissal.main();
  await reconcile.main();
  await inbox.main();
  await tombstones.main();
  await accepted.main();
  await convergence.main();
  await denials.main();
  await inventory.main();
}
