// Phone Overview reading order and touch scroll on Flutter Web.
// Needs a 375x667 app viewport, which the scenario asserts. The local runner
// opens headless Chrome with a 375x810 outer window for this target; the
// browser chrome takes the remaining ~143 px (same as the other phone
// journeys listed in the runner):
//   ./scripts/run_client_integration_web_local.sh \
//     integration_test/request_overview_order_phone_web_test.dart
import 'package:integration_test/integration_test.dart';

import '../test/features/beacon_view/request_overview_order_scroll_scenario.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  requestOverviewOrderScrollScenario();
}
