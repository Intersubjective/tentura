@Tags(['pg', 'mr', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/agent_guide_files_test.dart' as guide;
import '../mcp/mcp_invitations_pg_test.dart' as invitations;
import '../mcp/mcp_invite_seed_prompts_pg_test.dart' as prompts;
import '../mcp/mcp_phantom_invite_rotate_pg_test.dart' as links;
import '../mcp/mcp_phantom_lifecycle_coverage_pg_test.dart' as coverage;
import '../mcp/mcp_phantom_lifecycle_denial_pg_test.dart' as denial;
import '../mcp/mcp_phantom_link_pg_test.dart' as proposals;
import '../mcp/mcp_phantom_no_trust_pg_test.dart' as trust;
import '../mcp/mcp_phantom_shared_entries_pg_test.dart' as shared;
import '../mcp/mcp_phantom_unmerge_pg_test.dart' as unmerge;

Future<void> main() async {
  final suites = {
    'mcp_invitations_pg_test.dart': (invitations.main, invitations.actor),
    'mcp_phantom_invite_rotate_pg_test.dart': (links.main, links.actor),
    'mcp_invite_seed_prompts_pg_test.dart': (prompts.main, prompts.actor),
    'mcp_phantom_link_pg_test.dart': (proposals.main, proposals.actor),
    'mcp_phantom_unmerge_pg_test.dart': (unmerge.main, unmerge.actor),
    'mcp_phantom_shared_entries_pg_test.dart': (shared.main, shared.actor),
    'mcp_phantom_lifecycle_denial_pg_test.dart': (denial.main, denial.actor),
    'mcp_phantom_no_trust_pg_test.dart': (trust.main, trust.actor),
  };
  final registered = <String, Set<String>>{};
  for (final suite in suites.entries) {
    final (run, clients) = suite.value;
    await run();
    registered[suite.key] = clients.successful;
  }
  guide.invitationLifecycleGuideTests();
  coverage.coverageTests(registered: registered);
}
