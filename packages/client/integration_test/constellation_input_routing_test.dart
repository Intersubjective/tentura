import 'package:integration_test/integration_test.dart';

import 'constellation_interactive_flows_test.dart'
    show registerFieldInputRouting;

// A web drive runs an entire entry point. Limit this one to the input matrix.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerFieldInputRouting();
}
