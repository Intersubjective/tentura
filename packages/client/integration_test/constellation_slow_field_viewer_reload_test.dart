import 'dart:js_interop';

import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'constellation_interactive_flows_test.dart'
    show registerFieldViewerSwitch;
import 'support/field_viewer_reload.dart';

Future<void> main() async {
  if (isFieldInspection) {
    final navigation =
        web.window.performance.getEntriesByType('navigation').toDart.single
            as web.PerformanceNavigationTiming;
    if (navigation.type == 'reload') {
      // Model a cold document whose app startup is delayed under load. Let
      // the initial ready handshake finish normally; only the second document
      // is slow. The real app still boots and produces its own snapshot.
      await Future<void>.delayed(const Duration(seconds: 61));
    }
    return launchFieldInspection();
  }
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerFieldViewerSwitch(slowPhoneInspectionOnly: true);
}
