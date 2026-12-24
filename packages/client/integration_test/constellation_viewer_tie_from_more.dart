import 'package:integration_test/integration_test.dart';

import 'constellation_suggested_tie_accessibility_test.dart'
    show registerViewerTieFromMoreTests;

// flutter drive selects a target rather than filtering by test name.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerViewerTieFromMoreTests();
}
