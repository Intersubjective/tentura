@Tags(['pg', 'multi-connection', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_request_reuse_inventory_test.dart' as inventory;
import '../posts/mcp_post_create_request_facts_pg_test.dart' as grown_facts;
import '../posts/mcp_post_create_request_pg_test.dart' as growing;
import '../posts/mcp_post_create_request_policy_pg_test.dart' as policy;
import '../posts/mcp_post_create_request_race_pg_test.dart' as race;
import '../posts/mcp_post_request_candidates_pg_test.dart' as candidates;
import '../requests/mcp_child_create_pg_test.dart' as child_creation;
import '../requests/mcp_child_promotion_pg_test.dart' as promotion;
import '../requests/mcp_request_reuse_denial_pg_test.dart' as denial;
import '../requests/mcp_request_reuse_facts_pg_test.dart' as facts;
import '../requests/mcp_request_reuse_media_pg_test.dart' as media;
import '../requests/mcp_request_reuse_pg_test.dart' as reuse;
import '../requests/mcp_request_reuse_plan_pg_test.dart' as plan;

Future<void> main() async {
  await inventory.main();
  await reuse.main();
  await media.main();
  await plan.main();
  await facts.main();
  await denial.main();
  await candidates.main();
  await growing.main();
  await policy.main();
  await grown_facts.main();
  await race.main();
  await promotion.main();
  await child_creation.main();
}
