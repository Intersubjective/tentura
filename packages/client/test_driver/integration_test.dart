import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';
import 'package:webdriver/async_io.dart';

Future<void> main() => integrationDriver(
  // Synchronize trusted input with the focused browser editor. No image is
  // compared. Flutter's enterText does not populate Chrome's undo stack.
  onScreenshot: (step, _, [args]) async {
    if (step != 'type-field-query' && step != 'undo-field-edit') return false;
    final browser = fromExistingSessionSync(
      Platform.environment['DRIVER_SESSION_ID']!,
      WebDriverSpec.W3c,
      uri: Uri.parse(Platform.environment['DRIVER_SESSION_URI']!),
    );
    if (step == 'type-field-query') {
      await browser.keyboard.sendKeys('a');
    } else {
      await browser.keyboard.sendChord([Keyboard.control, 'z']);
    }
    return true;
  },
);
