import 'package:integration_test/integration_test.dart';

import '../test/features/beacon_view/overview_named_actions_scenario.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  overviewNamedActionsScenario(keyboard: true);
}
