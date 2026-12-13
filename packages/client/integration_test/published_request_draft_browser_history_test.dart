import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'request_draft_browser_history_test.dart'
    show exerciseRequestDraftHistory;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'the same Request draft survives browser navigation until publication',
    (tester) => exerciseRequestDraftHistory(tester, publish: true),
    // Model an ordinary browser session, where the application does not
    // activate assistive technology on startup. The separate forwarding
    // accessibility journey explicitly exercises the semantics tree.
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
