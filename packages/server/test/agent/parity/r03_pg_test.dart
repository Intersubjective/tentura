@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_request_forward_candidates_pg_test.dart' as candidates;
import '../mcp/mcp_scoped_forwarding_inventory_test.dart' as inventory;
import '../requests/mcp_forward_path_pg_test.dart' as paths;
import '../requests/mcp_forward_reads_denial_pg_test.dart' as denials;
import '../requests/mcp_forward_tree_paging_pg_test.dart' as paging;
import '../requests/mcp_forward_tree_pg_test.dart' as tree;
import '../requests/mcp_forward_tree_privacy_pg_test.dart' as privacy;
import '../requests/mcp_inbound_forwards_pg_test.dart' as inbound;

Future<void> main() async {
  await inventory.main();
  await tree.main();
  await privacy.main();
  await inbound.main();
  await paths.main();
  await candidates.main();
  await paging.main();
  await denials.main();
}
