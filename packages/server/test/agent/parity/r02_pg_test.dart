@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_delegated_coordination_inventory_test.dart' as inventory;
import '../mcp/mcp_knowledge_pg_fixture.dart' show knowledgeHasuraSkipReason;
import '../requests/mcp_author_invite_pg_test.dart' as invitations;
import '../requests/mcp_delegated_authority_pg_test.dart' as authority;
import '../requests/mcp_questions_moderation_pg_test.dart' as questions;
import '../requests/mcp_steward_promote_pg_test.dart' as stewardship;
import '../requests/mcp_team_acquaintances_pg_test.dart' as team;

Future<void> main() async {
  final unavailable = await knowledgeHasuraSkipReason();
  if (unavailable != null) {
    throw StateError(
      'Hasura is required for the admitted roster and team acquaintances: $unavailable',
    );
  }
  await inventory.main();
  await invitations.main();
  await stewardship.main();
  await team.main();
  await questions.main();
  await authority.main();
}
