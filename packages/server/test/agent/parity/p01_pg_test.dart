@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_post_lifecycle_inventory_test.dart' as inventory;
import '../posts/mcp_post_chat_access_pg_test.dart' as chat_access;
import '../posts/mcp_post_first_responses_pg_test.dart' as first_responses;
import '../posts/mcp_post_lifecycle_pg_test.dart' as lifecycle;
import '../posts/mcp_post_mute_pg_test.dart' as mute;
import '../posts/mcp_post_shorten_close_pg_test.dart' as shorten_close;
import '../posts/mcp_post_visibility_pg_test.dart' as visibility;

// The Post lifecycle over HTTP MCP against real PostgreSQL.
//
// - first_responses: the author reads the first responders the app's
//   PostFirstResponsesFetch shows; anyone else gets the unknown-Post refusal.
// - lifecycle: participation (author, addressee, left), leave and return as
//   the app's PostLeave/PostReturn store them, expiry, retries, the
//   operation log and the write scope.
// - mute: BeaconMuteSet/BeaconMuteClear parity without changing Chat access.
// - visibility: kind, status and end for the author and addressees only;
//   strangers get byte-identical unknown-ID refusals.
// - shorten_close: PostCase's lifetime rules and author-only close.
// - chat_access: after each transition, MCP Post Chat access equals the app's.
// - inventory: the coverage rows, frozen schemas and RU/EN guide.
//
// Each suite's main() registers its own group with its own database; their
// mains are async, so they are awaited here, not wrapped in group().
Future<void> main() async {
  group('Post lifecycle inventory and guide', inventory.main);
  await first_responses.main();
  await lifecycle.main();
  await mute.main();
  await visibility.main();
  await shorten_close.main();
  await chat_access.main();
}
