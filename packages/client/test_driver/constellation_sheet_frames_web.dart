import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';
import 'package:webdriver/async_io.dart';

Future<void> main() async {
  final environment = Platform.environment;
  final browser = fromExistingSessionSync(
    environment['DRIVER_SESSION_ID']!,
    WebDriverSpec.W3c,
    uri: Uri.parse(environment['DRIVER_SESSION_URI']!),
  );
  // Use the integration_test screenshot handshake to ask the host to send
  // trusted input to the live page. No image is saved or compared.
  await integrationDriver(
    onScreenshot: (step, _, [args]) async {
      if (step != 'touch-sheet-control') return false;
      for (final down in [true, false]) {
        await browser.postRequest('goog/cdp/execute', {
          'cmd': 'Input.dispatchTouchEvent',
          'params': {
            'type': down ? 'touchStart' : 'touchEnd',
            'touchPoints': [
              if (down) {'x': args!['x'], 'y': args['y']},
            ],
          },
        });
      }
      return true;
    },
  );
}
