@Tags(['pg', 'multi-connection', 'repo-files'])
library;

import 'package:test/test.dart';

import '../../support/isolated_hasura_session.dart';
import '../mcp/mcp_forwarding_controls_inventory_test.dart' as inventory;
import '../mcp/mcp_routing_mute_pg_test.dart' as routing;
import '../posts/mcp_forwarding_open_pg_test.dart' as availability;
import '../requests/mcp_forward_controls_denial_pg_test.dart' as denials;
import '../requests/mcp_forward_controls_safety_pg_test.dart' as safety;
import '../requests/mcp_forward_mark_read_pg_test.dart' as receipts;
import '../requests/mcp_offered_forward_pg_test.dart' as offers;
import '../requests/mcp_pending_forwards_pg_test.dart' as pending;
import '../requests/mcp_pending_forwards_signup_pg_test.dart' as signup;
import '../requests/mcp_preapproval_revoke_pg_test.dart' as preapproval;
import '../requests/mcp_request_share_pg_test.dart' as sharing;
import '../requests/mcp_share_cancel_pg_test.dart' as cancellation;
import '../requests/mcp_share_update_pg_test.dart' as update;

Future<void> main() async {
  await IsolatedHasuraSession.evidenceSkipReason(
    'app read of an opened forwarding policy',
  );
  await inventory.main();
  await update.main();
  await cancellation.main();
  await signup.main();
  await pending.main();
  await offers.main();
  await sharing.main();
  await preapproval.main();
  await availability.main();
  await routing.main();
  await receipts.main();
  await safety.main();
  await denials.main();
}
