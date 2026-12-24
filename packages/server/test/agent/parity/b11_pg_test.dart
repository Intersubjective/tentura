@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../evals/community_onboarding_db_grader_pg_test.dart' as database;
import '../evals/community_onboarding_grader_test.dart' as transcripts;
import '../mcp/agent_guide_files_test.dart' as guide;
import '../mcp/mcp_agent_guide_pg_test.dart' as http;
import '../mcp/mcp_coverage_inventory_test.dart' as inventory;

Future<void> main() async {
  await http.main();
  guide.main();
  inventory.main(auditLiveCoverage: true);
  transcripts.main();
  await database.main();
}
