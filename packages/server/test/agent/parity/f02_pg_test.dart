@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../discussion/mcp_discussion_fact_quote_pg_test.dart' as quotes;
import '../discussion/mcp_discussion_legacy_payloads_pg_test.dart' as legacy;
import '../mcp/mcp_fact_write_inventory_test.dart' as inventory;
import '../requests/mcp_fact_attachment_write_pg_test.dart' as attachments;
import '../requests/mcp_fact_correct_pg_test.dart' as corrections;
import '../requests/mcp_fact_pin_pg_test.dart' as pinning;
import '../requests/mcp_fact_read_only_pg_test.dart' as read_only;
import '../requests/mcp_fact_remove_pg_test.dart' as removal;
import '../requests/mcp_fact_restore_pg_test.dart' as restoration;
import '../requests/mcp_fact_visibility_pg_test.dart' as visibility;
import '../requests/mcp_fact_write_denial_pg_test.dart' as access;
import '../requests/mcp_fact_write_replay_pg_test.dart' as safety;

Future<void> main() async {
  await inventory.main();
  await pinning.main();
  await corrections.main();
  await visibility.main();
  await removal.main();
  await restoration.main();
  await attachments.main();
  await legacy.main();
  await quotes.main();
  await read_only.main();
  await access.main();
  await safety.main();
}
