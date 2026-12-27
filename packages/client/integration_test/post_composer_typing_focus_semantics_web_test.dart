// TENTURA_WEB_CHROME_NO_SANDBOX=1 scripts/run_client_integration_web_local.sh \
//   integration_test/post_composer_typing_focus_semantics_web_test.dart

import 'support/post_composer_typing_journey.dart';

void main() => postComposerTypingJourneys(semantics: true);
