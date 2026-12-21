@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/agent_guide_files_test.dart' as guide;
import '../mcp/mcp_capability_labels_pg_test.dart' as labels;
import '../mcp/mcp_capability_outward_pg_test.dart' as outward;
import '../mcp/mcp_contacts_pg_test.dart' as contacts;
import '../mcp/mcp_contexts_pg_test.dart' as contexts;
import '../mcp/mcp_knowledge_coverage_pg_test.dart' as coverage;
import '../mcp/mcp_people_context_pg_test.dart' as batch;
import '../mcp/mcp_people_list_pg_test.dart' as history;
import '../mcp/mcp_person_notes_pg_test.dart' as notes;
import '../mcp/mcp_person_tag_evidence_pg_test.dart' as evidence;
import '../mcp/mcp_private_avatars_pg_test.dart' as avatars;
import '../mcp/mcp_private_knowledge_side_effects_pg_test.dart' as privacy;

Future<void> main() async {
  final suites = {
    'mcp_contacts_pg_test.dart': contacts.main,
    'mcp_person_notes_pg_test.dart': notes.main,
    'mcp_private_avatars_pg_test.dart': avatars.main,
    'mcp_capability_labels_pg_test.dart': labels.main,
    'mcp_person_tag_evidence_pg_test.dart': evidence.main,
    'mcp_contexts_pg_test.dart': contexts.main,
    'mcp_people_list_pg_test.dart': history.main,
    'mcp_people_context_pg_test.dart': batch.main,
    'mcp_capability_outward_pg_test.dart': outward.main,
    'mcp_private_knowledge_side_effects_pg_test.dart': privacy.main,
  };
  final registered = <String>{};
  for (final suite in suites.entries) {
    await suite.value();
    registered.add(suite.key);
  }
  guide.personalKnowledgeGuideTests();
  coverage.coverageTests(registered: registered);
}
