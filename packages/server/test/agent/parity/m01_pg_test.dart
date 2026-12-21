@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_discussion_read_inventory_test.dart' as inventory;
import '../mcp/mcp_discussion_read_pg_test.dart' as history;
import '../mcp/mcp_discussion_structured_read_pg_test.dart' as structured;

// Structured conversations over HTTP MCP against real PostgreSQL.
//
// - history: Discussion, Questions and Post Chat history, paging, scope
//   challenge and no read receipts (the existing compatible contract).
// - structured: reply links, mentions, Fact quotes, attachment metadata,
//   edits, reactions, system events, linked objects and promoted Requests
//   equal BeaconRoomCase's projection for the same viewer; target lookup by
//   message_id; Post Chat and Questions boundaries; tools/list schema.
// - inventory: the coverage rows, test path and RU/EN guide for the read.
Future<void> main() async {
  group('discussion read inventory and guide', inventory.main);
  await history.main();
  await structured.main();
}
