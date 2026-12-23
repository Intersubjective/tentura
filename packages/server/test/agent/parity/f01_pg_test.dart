@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_fact_inventory_test.dart' as inventory;
import '../requests/mcp_fact_attachment_pg_test.dart' as attachments;
import '../requests/mcp_fact_denial_pg_test.dart' as access;
import '../requests/mcp_fact_destinations_pg_test.dart' as destinations;
import '../requests/mcp_fact_history_pg_test.dart' as history;
import '../requests/mcp_fact_origin_pg_test.dart' as origins;
import '../requests/mcp_fact_read_pg_test.dart' as reads;
import '../requests/mcp_fact_search_pg_test.dart' as search;

Future<void> main() async {
  await inventory.main();
  await reads.main();
  await search.main();
  await history.main();
  await access.main();
  await attachments.main();
  await origins.main();
  await destinations.main();
}
