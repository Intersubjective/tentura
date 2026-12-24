import '../../../integration_test/support/text_input_sheet_scenario.dart';
import '../../support/phone_surface.dart';

void main() {
  textInputSheetTests(prepare: usePhoneSurface, viewport: kPhoneSurface);
  editorSheetInsetTests(prepare: usePhoneSurface, viewport: kPhoneSurface);
}
