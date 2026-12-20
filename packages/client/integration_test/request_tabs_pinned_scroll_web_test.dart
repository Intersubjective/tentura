import 'package:integration_test/integration_test.dart';

import '../test/features/beacon_view/request_reading_position_scenario.dart';
import '../test/features/beacon_view/request_tabs_scroll_scenario.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  requestTabsScrollScenario();
  requestReadingPositionScenario();
}
