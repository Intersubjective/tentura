import 'package:integration_test/integration_test.dart';

import 'constellation_interactive_flows_test.dart'
    show
        registerFieldRapidFitAllWithDiagonalPins,
        registerFieldRapidFitAllWithHorizontalPins;

// The web driver runs a whole entry point. Register only the phone camera cases.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerFieldRapidFitAllWithDiagonalPins();
  registerFieldRapidFitAllWithHorizontalPins();
}
