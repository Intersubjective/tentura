@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_child_requests_inventory_test.dart' as inventory;
import '../requests/mcp_child_completion_pg_test.dart' as completion;
import '../requests/mcp_child_create_pg_test.dart' as creation;
import '../requests/mcp_child_denial_pg_test.dart' as denial;
import '../requests/mcp_child_descendants_pg_test.dart' as descendants;
import '../requests/mcp_child_facts_pg_test.dart' as facts;
import '../requests/mcp_child_navigation_pg_test.dart' as navigation;
import '../requests/mcp_child_publish_pg_test.dart' as publication;
import '../requests/mcp_plan_links_pg_test.dart' as plan;

Future<void> main() async {
  await inventory.main();
  await creation.main();
  await facts.main();
  await denial.main();
  await publication.main();
  await navigation.main();
  await descendants.main();
  await plan.main();
  await completion.main();
}
