@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../discussion/mcp_discussion_act_mark_read_pg_test.dart' as receipts;
import '../discussion/mcp_discussion_act_pg_test.dart' as reactions;
import '../discussion/mcp_discussion_cross_scope_pg_test.dart' as cross_scope;
import '../discussion/mcp_discussion_delete_pg_test.dart' as delete;
import '../discussion/mcp_discussion_edit_pg_test.dart' as edit;
import '../discussion/mcp_discussion_invalidation_pg_test.dart' as invalidation;
import '../discussion/mcp_discussion_legacy_payloads_pg_test.dart' as legacy;
import '../discussion/mcp_discussion_mention_pg_test.dart' as mentions;
import '../discussion/mcp_discussion_now_line_pg_test.dart' as now_line;
import '../discussion/mcp_discussion_post_pg_test.dart' as post;
import '../discussion/mcp_discussion_reply_pg_test.dart' as reply;
import '../discussion/mcp_discussion_semantic_done_pg_test.dart'
    as semantic_done;
import '../discussion/mcp_discussion_watermarks_pg_test.dart' as watermarks;
import '../mcp/mcp_discussion_actions_inventory_test.dart' as inventory;

// Conversation actions over HTTP MCP against real PostgreSQL.
//
// - legacy: payloads shaped by the frozen 2025-11-25 schemas still apply
//   through /mcp and return the frozen result shape.
// - post, edit, delete, reactions: the existing writes keep their old
//   payloads and results (compatibility), with edit and delete parity.
// - reply, mentions: reply targets and explicit mentions of eligible members
//   as the app's RoomMessageCreate/RoomMessageEdit store and announce them.
// - cross_scope: foreign, hidden or unknown targets get one refusal and no
//   write.
// - now_line, semantic_done: the app's next step (with base revision) and
//   "done" marker.
// - watermarks, receipts: peer read watermarks equal the app's; reading never
//   marks seen, only mark_read does.
// - invalidation: each MCP write hints other members as the app's does.
// - inventory: the coverage rows, frozen schemas and RU/EN guide.
//
// Each suite's main() registers its own group named after the suite, with
// its own database, setUpAll and setUp (DiscussionPgFixture.register passes
// grouped: true). Their mains are async (they probe Postgres before declaring
// tests) and a group body must be synchronous, so they are awaited here, not
// wrapped in group().
Future<void> main() async {
  group('conversation actions inventory and guide', inventory.main);
  await legacy.main();
  await post.main();
  await edit.main();
  await delete.main();
  await reactions.main();
  await reply.main();
  await mentions.main();
  await cross_scope.main();
  await now_line.main();
  await semantic_done.main();
  await watermarks.main();
  await receipts.main();
  await invalidation.main();
}
