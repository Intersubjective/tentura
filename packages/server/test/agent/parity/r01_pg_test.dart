@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../../support/isolated_hasura_session.dart';
import '../mcp/mcp_participants_admission_inventory_test.dart' as inventory;
import '../requests/mcp_admission_policy_pg_test.dart' as policy;
import '../requests/mcp_coordination_response_pg_test.dart' as responses;
import '../requests/mcp_decline_and_remove_pg_test.dart' as removal;
import '../requests/mcp_decline_remaining_pg_test.dart' as remaining;
import '../requests/mcp_offer_accept_pg_test.dart' as acceptance;
import '../requests/mcp_participants_read_pg_test.dart' as reads;
import '../requests/mcp_release_commitment_pg_test.dart' as release;
import '../requests/mcp_role_label_pg_test.dart' as labels;

// Each group uses its own disposable database and the production HTTP route.
Future<void> main() async {
  await IsolatedHasuraSession.evidenceSkipReason(
    'participant GraphQL parity (offers, roster, room '
    'access, admission, removal, decline remaining and release)',
  );
  await inventory.main();
  await reads.main();
  await acceptance.main();
  await removal.main();
  await remaining.main();
  await labels.main();
  await responses.main();
  await release.main();
  await policy.main();
}
