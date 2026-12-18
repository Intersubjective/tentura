import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';
import 'package:webdriver/async_io.dart';

Future<void> main() => integrationDriver(onScreenshot: dispatchSheetTouch);

// Use the integration_test screenshot handshake to ask the host to send
// trusted input to the live page. No image is saved or compared.
Future<bool> dispatchSheetTouch(
  String step,
  List<int> _, [
  Map<String, Object?>? args,
]) async {
  if (step != 'touch-sheet-control' && step != 'tap-reloaded-field-preview') {
    return false;
  }
  final point = args!;
  final environment = Platform.environment;
  final browser = fromExistingSessionSync(
    environment['DRIVER_SESSION_ID']!,
    WebDriverSpec.W3c,
    uri: Uri.parse(environment['DRIVER_SESSION_URI']!),
  );
  if (point['device'] == 'mouse') {
    for (final down in [true, false]) {
      await browser.postRequest('goog/cdp/execute', {
        'cmd': 'Input.dispatchMouseEvent',
        'params': {
          'type': down ? 'mousePressed' : 'mouseReleased',
          'button': 'left',
          'clickCount': 1,
          'x': point['x'],
          'y': point['y'],
        },
      });
    }
    return true;
  }
  for (final down in [true, false]) {
    await browser.postRequest('goog/cdp/execute', {
      'cmd': 'Input.dispatchTouchEvent',
      'params': {
        'type': down ? 'touchStart' : 'touchEnd',
        'touchPoints': [
          if (down) {'x': point['x'], 'y': point['y']},
        ],
      },
    });
  }
  return true;
}
