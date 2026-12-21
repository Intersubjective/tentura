@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_media_inventory_test.dart' as inventory;
import '../mcp/mcp_media_pg_test.dart' as media;

// Authorized media over HTTP MCP against real PostgreSQL.
//
// - media: Post draft attach/remove, message attach, metadata and content
//   retrieval; bounds, quota, orphan cleanup, content type, ownership,
//   replay, revoked download, hostile names/URLs and no credential exposure.
// - inventory: the coverage rows, frozen schemas and RU/EN guide.
Future<void> main() async {
  group('media inventory and guide', inventory.main);
  await media.main();
}
