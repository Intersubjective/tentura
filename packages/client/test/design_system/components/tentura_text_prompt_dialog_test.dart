import 'package:tentura/design_system/tentura_design_system.dart';

import '../fixtures/tentura_text_prompt_dialog_probe.dart';

void main() => registerTextPromptDialogTests(
  showString: TenturaTextPromptDialog.show<String>,
  showInt: TenturaTextPromptDialog.show<int>,
);
