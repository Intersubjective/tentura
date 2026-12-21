@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../../api/controllers/blocked_request_invite_preview_pg_test.dart'
    as blocked_request;
import '../../api/controllers/forwarded_request_invite_preview_pg_test.dart'
    as personal_request_link;
import '../../api/controllers/invite_accept_existing_controller_test.dart'
    as accept_existing;
import '../../api/controllers/invite_preview_controller_test.dart'
    as preview_controller;
import '../../api/controllers/invitee_journey_pg_test.dart' as journey;

// The invitee's journey through basic and Request links over real HTTP and
// Postgres: allowed inviter, Request purpose, signup and signed-in
// acceptance, expired and deleted links, private notes, no automatic
// admission and Questions before commitment.
//
// Two neighbours run as their own entry points rather than through this
// file:
// - test/api/controllers/person_linked_invitation_pg_test.dart (person-linked
//   links: acceptance, no expiry, lookup privacy) declares its DI setUpAll at
//   the top level after an await, so importing it here would configure the
//   shared getIt under every other group in this isolate.
// - test/agent/mcp/mcp_coverage_inventory_test.dart (the B13 inventory rows
//   and the B13 section of docs/plans/mcp-coverage.md) checks documentation
//   state, not invite behaviour.
Future<void> main() async {
  await journey.main();
  await blocked_request.main();
  await personal_request_link.main();
  group('invite preview controller contract', preview_controller.main);
  group('accept-as-existing controller contract', accept_existing.main);
}
