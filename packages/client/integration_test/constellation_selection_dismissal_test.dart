import 'package:integration_test/integration_test.dart';

import 'constellation_interactive_flows_test.dart'
    show registerFieldSelectionDismissal;

// The web driver runs a whole entry point. Register only the selection matrix.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerFieldSelectionDismissal();
}
