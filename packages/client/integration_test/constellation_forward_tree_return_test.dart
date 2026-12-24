import 'package:integration_test/integration_test.dart';

import 'constellation_interactive_flows_test.dart'
    show registerFieldForwardTreeReturn;

// The browser runner selects whole entry points. Run just the tree journeys.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerFieldForwardTreeReturn();
}
