import 'package:integration_test/integration_test.dart';

import 'constellation_interactive_flows_test.dart'
    show registerMixedFieldSelection;

// flutter drive runs a whole target. Isolate the category matrix for QA.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerMixedFieldSelection();
}
