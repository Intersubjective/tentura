import 'package:integration_test/integration_test.dart';

import 'support/text_input_sheet_scenario.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  editorSheetInsetTests(checkEscape: true);
}
