import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';
import 'package:webdriver/async_io.dart';

import 'constellation_sheet_frames_web.dart' show dispatchSheetTouch;

Future<void> main() => integrationDriver(
  // Synchronize trusted input with the focused browser editor. No image is
  // compared. Flutter's enterText does not populate Chrome's undo stack.
  onScreenshot: (step, bytes, [args]) async {
    if (step == 'touch-sheet-control' || step == 'tap-reloaded-field-preview') {
      return dispatchSheetTouch(step, bytes, args);
    }
    if (!const {
      'type-field-query',
      'activate-field-rule',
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
    if (step == 'activate-field-rule') {
      // CDP routes trusted keys into the currently focused document,
      // including a reloaded child frame.
      for (final type in ['keyDown', 'keyUp']) {
        await browser.postRequest('goog/cdp/execute', {
          'cmd': 'Input.dispatchKeyEvent',
          'params': {
            'type': type,
            'key': 'Enter',
            'code': 'Enter',
            'windowsVirtualKeyCode': 13,
          },
        });
      }
    } else if (step == 'type-field-query') {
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
