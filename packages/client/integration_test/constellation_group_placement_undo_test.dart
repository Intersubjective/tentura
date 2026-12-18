import 'package:integration_test/integration_test.dart';

import 'constellation_save_preserves_field_test.dart'
    show registerGroupPlacementUndo;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerGroupPlacementUndo();
}
