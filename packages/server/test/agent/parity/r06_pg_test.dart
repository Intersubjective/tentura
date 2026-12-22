/// Server parity only. Verify the rendered helper result separately with
/// scripts/run_client_integration_web_local.sh integration_test/closure_episode_e2e_test.dart
@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_request_review_inventory_test.dart' as inventory;
import '../requests/mcp_request_review_author_pg_test.dart' as author;
import '../requests/mcp_request_review_credit_pg_test.dart' as credit;
import '../requests/mcp_request_review_denial_pg_test.dart' as denial;
import '../requests/mcp_request_review_joiner_pg_test.dart' as joiner;
import '../requests/mcp_request_review_marks_pg_test.dart' as marks;
import '../requests/mcp_request_review_read_pg_test.dart' as read;
import '../requests/mcp_request_review_replay_pg_test.dart' as replay;
import '../requests/mcp_request_review_revoke_pg_test.dart' as revoke;
import '../requests/mcp_request_review_vote_pg_test.dart' as vote;

Future<void> main() async {
  await inventory.main();
  await read.main();
  await author.main();
  await vote.main();
  await marks.main();
  await credit.main();
  await revoke.main();
  await denial.main();
  await replay.main();
  await joiner.main();
}
