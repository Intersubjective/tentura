import 'package:integration_test/integration_test.dart';

import 'constellation_interactive_flows_test.dart'
    show registerFieldTrustCounts;
import 'support/field_viewer_reload.dart';

// Keep the local web driver scoped to the automatic-tag reload matrix.
Future<void> main() async {
  if (isFieldInspection) return launchFieldInspection();
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerFieldTrustCounts();
}
