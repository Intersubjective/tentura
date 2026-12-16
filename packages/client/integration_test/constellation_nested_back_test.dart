import 'package:integration_test/integration_test.dart';

import 'constellation_interactive_flows_test.dart' show registerFieldNestedBack;

// The web driver runs a whole entry point. Register only nested Back flows.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerFieldNestedBack();
}
