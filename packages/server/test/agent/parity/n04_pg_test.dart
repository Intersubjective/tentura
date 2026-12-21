@Tags(['pg', 'mr', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/agent_guide_files_test.dart' as guide;
import '../mcp/mcp_invite_genealogy_pg_test.dart' as genealogy;
import '../mcp/mcp_network_changes_pg_test.dart' as changes;
import '../mcp/mcp_network_coverage_pg_test.dart' as coverage;
import '../mcp/mcp_network_differencing_pg_test.dart' as privacy;
import '../mcp/mcp_network_paging_pg_test.dart' as paging;
import '../mcp/mcp_network_statistics_pg_test.dart' as statistics;
import '../mcp/mcp_person_relationships_pg_test.dart' as relationships;
import '../mcp/mcp_request_member_webs_pg_test.dart' as members;

// McpPgFixture.register awaits the disposable PG availability check. The
// pinned test_api RemoteListener awaits declarer.declare(main) before build().
Future<void> main() async {
  guide.networkGuideTests();
  final suites = {
    'network_statistics': (statistics.main, statistics.actor),
    'invite_genealogy': (genealogy.main, genealogy.actor),
    'person_relationships': (relationships.main, relationships.actor),
    'request_member_webs': (members.main, members.actor),
    'network_changes': (changes.main, changes.actor),
    'network_differencing': (privacy.main, privacy.actor),
    'network_paging': (paging.main, paging.actor),
  };
  final successful = <String, Set<String>>{};
  for (final entry in suites.entries) {
    final (run, actor) = entry.value;
    await run();
    successful['packages/server/test/agent/mcp/mcp_${entry.key}_pg_test.dart'] =
        actor.successful;
  }
  await coverage.coverageTests(registered: successful);
}
