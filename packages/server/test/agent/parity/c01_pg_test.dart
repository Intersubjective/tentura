@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../discussion/mcp_discussion_poll_pg_test.dart' as polls;
import '../mcp/mcp_discussion_poll_inventory_test.dart' as inventory;

Future<void> main() async {
  await inventory.main();
  await polls.main();
}
