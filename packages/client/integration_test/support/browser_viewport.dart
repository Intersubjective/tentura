import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

/// Resize the actual Chrome viewport through the integration test driver.
Future<void> ensureChromeViewport(WidgetTester tester, Size size) async {
  final width = size.width.round();
  final height = size.height.round();
  if (web.window.innerWidth == width && web.window.innerHeight == height) {
    return;
  }
  await tester.pumpWidget(const SizedBox.shrink());
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  await binding
      .takeScreenshot('request-phone-viewport', {
        'width': width,
        'height': height,
      })
      .timeout(const Duration(seconds: 10));
  await tester.pump();
  expect(web.window.innerWidth, width);
  expect(web.window.innerHeight, height);
}
