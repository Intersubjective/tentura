import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';
import 'package:webdriver/async_io.dart';

Future<void> main() => integrationDriver(
  // Synchronize trusted input with the focused browser editor. No image is
  // compared. Flutter's enterText does not populate Chrome's undo stack.
  onScreenshot: (step, _, [args]) async {
    if (!const {
      'type-field-query',
      'undo-field-edit',
      'redo-field-edit',
    }.contains(step)) {
      return false;
    }
    final browser = fromExistingSessionSync(
      Platform.environment['DRIVER_SESSION_ID']!,
      WebDriverSpec.W3c,
      uri: Uri.parse(Platform.environment['DRIVER_SESSION_URI']!),
    );
    if (step == 'type-field-query') {
      if (args?['replacement'] case final String query) {
        await browser.keyboard.sendChord([Keyboard.control, 'a']);
        await browser.keyboard.sendKeys(query);
      } else {
        await browser.keyboard.sendKeys('a');
      }
    } else {
      await browser.keyboard.sendChord([
        Keyboard.control,
        if (step == 'redo-field-edit') Keyboard.shift,
        'z',
      ]);
    }
    return true;
  },
);
