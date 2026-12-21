@Tags(['pg', 'mr', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/agent_guide_files_test.dart' as guide;
import '../mcp/mcp_field_acknowledge_pg_test.dart' as acknowledgement;
import '../mcp/mcp_field_anchors_pg_test.dart' as placement;
import '../mcp/mcp_field_get_pg_test.dart' as legacy_field;
import '../mcp/mcp_field_hide_pg_test.dart' as visibility;
import '../mcp/mcp_field_layout_snapshots_pg_test.dart' as layouts;
import '../mcp/mcp_field_search_pg_test.dart' as search;
import '../mcp/mcp_field_tag_magnets_pg_test.dart' as magnets;
import '../mcp/mcp_field_tags_coverage_pg_test.dart' as coverage;
import '../mcp/mcp_field_tags_paging_pg_test.dart' as paging;
import '../mcp/mcp_person_tag_membership_pg_test.dart' as membership;
import '../mcp/mcp_person_tag_suggestions_pg_test.dart' as suggestions;
import '../mcp/mcp_person_tags_crud_pg_test.dart' as tags;
import '../mcp/mcp_tags_list_pg_test.dart' as legacy_tags;

Future<void> main() async {
  await legacy_field.main();
  await legacy_tags.main();
  final suites = {
    'mcp_field_anchors_pg_test.dart': (placement.main, placement.actor),
    'mcp_field_tag_magnets_pg_test.dart': (magnets.main, magnets.actor),
    'mcp_field_layout_snapshots_pg_test.dart': (layouts.main, layouts.actor),
    'mcp_field_hide_pg_test.dart': (visibility.main, visibility.actor),
    'mcp_field_search_pg_test.dart': (search.main, search.actor),
    'mcp_field_acknowledge_pg_test.dart': (
      acknowledgement.main,
      acknowledgement.actor,
    ),
    'mcp_person_tags_crud_pg_test.dart': (tags.main, tags.actor),
    'mcp_person_tag_membership_pg_test.dart': (
      membership.main,
      membership.actor,
    ),
    'mcp_person_tag_suggestions_pg_test.dart': (
      suggestions.main,
      suggestions.actor,
    ),
    'mcp_field_tags_paging_pg_test.dart': (paging.main, paging.actor),
  };
  // Keep the live sets, not snapshots: calls run after test registration.
  final registered = <String, Set<String>>{
    'packages/server/test/agent/mcp/mcp_field_get_pg_test.dart':
        legacy_field.successful,
    'packages/server/test/agent/mcp/mcp_tags_list_pg_test.dart':
        legacy_tags.successful,
  };
  for (final suite in suites.entries) {
    final (run, clients) = suite.value;
    await run();
    registered['packages/server/test/agent/mcp/${suite.key}'] =
        clients.successful;
  }
  guide.fieldAndTagsGuideTests();
  await coverage.coverageTests(registered: registered);
}
