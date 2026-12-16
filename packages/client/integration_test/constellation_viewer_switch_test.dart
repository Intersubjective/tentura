import 'package:integration_test/integration_test.dart';

import 'constellation_interactive_flows_test.dart'
    show registerFieldViewerSwitch;
import 'support/field_viewer_reload.dart';

// The web driver runs a whole entry point, so expose just the switch matrix.
Future<void> main() async {
  if (isFieldInspection) return launchFieldInspection();
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerFieldViewerSwitch();
}
