import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';
import 'package:webdriver/async_io.dart';

Future<void> main() async {
  final sessionId = Platform.environment['DRIVER_SESSION_ID'];
  final sessionUri = Platform.environment['DRIVER_SESSION_URI'];
  if (sessionId == null || sessionUri == null) {
    throw StateError('This test requires the Chrome WebDriver session.');
  }
  final browser = fromExistingSessionSync(
    sessionId,
    WebDriverSpec.W3c,
    uri: Uri.parse(sessionUri),
  );
  // integration_test synchronizes with the host at each screenshot command.
  // No image comparison is performed.
  await integrationDriver(
    onScreenshot: (step, _, [args]) async {
      switch (step) {
        case 'type-inbox-note':
          await browser.keyboard.sendKeys(
            'First line${Keyboard.returnChar}Second line',
          );
        case 'press-enter':
          await browser.keyboard.sendKeys(
            Keyboard.end + Keyboard.returnChar,
          );
        case 'press-control-enter':
          await browser.keyboard.sendChord([
            Keyboard.control,
            Keyboard.returnChar,
          ]);
        default:
          return false;
      }
      return true;
    },
  );
}
