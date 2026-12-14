import 'package:integration_test/integration_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';

import '../test/features/beacon_view/beacon_view_desktop_split_scenario.dart';
import '../test/features/beacon_view/beacon_view_screen_harness.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(resetBeaconSplitNowPaneWidth);
  tearDown(unregisterBeaconViewHarnessGetIt);
  requestDesktopSplitScrollScenario();
  requestDesktopSplitFocusScenario();
}
