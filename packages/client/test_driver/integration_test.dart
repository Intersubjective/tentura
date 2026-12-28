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
      'set-composer-viewport',
      'set-content-viewport',
      'type-composer-text',
      'type-field-query',
      'type-discussion-draft',
      'request-phone-viewport',
      'room-poll-touch-path',
      'activate-field-rule',
      'start-field-pan',
      'finish-field-pan',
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
    if (step == 'set-composer-viewport' || step == 'set-content-viewport') {
      await browser.postRequest('goog/cdp/execute', {
        'cmd': 'Emulation.setDeviceMetricsOverride',
        'params': {
          'width': args!['width'],
          'height': args['height'],
          'deviceScaleFactor': 1,
          'mobile': false,
        },
      });
      return true;
    }
    if (step == 'type-composer-text') {
      // One trusted key at a time, at a person's pace: the app renders frames
      // between keys, as it does for a real typist.
      for (final rune in (args!['text']! as String).runes) {
        await browser.keyboard.sendKeys(String.fromCharCode(rune));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      return true;
    }
    if (step == 'request-phone-viewport') {
      // flutter drive does not always forward the app's debugPrint output.
      stdout.writeln(
        'Request Android soft keyboard: NOT RUN '
        '(REQUIRE_ANDROID_IME unset; desktop Chrome emulation only). '
        'Viewport: ${args?['width']}x${args?['height']}',
      );
      await browser.postRequest('goog/cdp/execute', {
        'cmd': 'Emulation.setDeviceMetricsOverride',
        'params': {
          'width': args!['width'],
          'height': args['height'],
          'deviceScaleFactor': 1,
          'mobile': false,
        },
      });
      return true;
    }
    if (step == 'room-poll-touch-path') {
      final points = (args!['points']! as List).cast<Map<String, Object?>>();
      Future<void> touch(String phase, List<Map<String, Object?>> path) =>
          browser.postRequest('goog/cdp/execute', {
            'cmd': 'Input.dispatchTouchEvent',
            'params': {'type': 'touch$phase', 'touchPoints': path},
          });
      await touch('Start', [points.first]);
      for (var leg = 1; leg < points.length; leg++) {
        final from = points[leg - 1];
        final to = points[leg];
        for (var part = 1; part <= 8; part++) {
          double at(String axis) {
            final start = from[axis]! as num;
            return start + ((to[axis]! as num) - start) * part / 8;
          }

          await touch('Move', [
            {'x': at('x'), 'y': at('y')},
          ]);
          await Future<void>.delayed(const Duration(milliseconds: 16));
        }
      }
      await touch('End', []);
      return true;
    }
    if (step == 'start-field-pan' || step == 'finish-field-pan') {
      final x = args?['x'];
      final y = args?['y'];
      final device = args?['device'];
      if (x is! int || y is! int || (device != 'touch' && device != 'mouse')) {
        throw ArgumentError.value(args, 'args', 'Invalid Field pan input');
      }
      final touch = device == 'touch';
      Future<void> send(String phase, int dx, int dy) async {
        final point = {'x': x + dx, 'y': y + dy};
        await browser.postRequest('goog/cdp/execute', {
          'cmd': touch
              ? 'Input.dispatchTouchEvent'
              : 'Input.dispatchMouseEvent',
          'params': touch
              ? {
                  'type': 'touch$phase',
                  'touchPoints': [if (phase != 'End') point],
                }
              : {
                  'type': switch (phase) {
                    'Start' => 'mousePressed',
                    'Move' => 'mouseMoved',
                    _ => 'mouseReleased',
                  },
                  'button': 'left',
                  'buttons': phase == 'End' ? 0 : 1,
                  'clickCount': phase == 'Move' ? 0 : 1,
                  ...point,
                },
        });
      }

      if (step == 'start-field-pan') {
        await send('Start', 0, 0);
        for (var i = 1; i <= 6; i++) {
          await send('Move', 6 * i, 3 * i);
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      } else {
        // The finger stays down across the two calls so the app can sample
        // the camera after gesture recognition but before the measured move.
        await send('Move', 52, 26);
        await Future<void>.delayed(const Duration(milliseconds: 250));
        await send('End', 52, 26);
      }
    } else if (step == 'activate-field-rule') {
      // CDP routes trusted keys into the currently focused document,
      // including a reloaded child frame.
      final space = args?['code'] == 'Space';
      for (final type in ['keyDown', 'keyUp']) {
        await browser.postRequest('goog/cdp/execute', {
          'cmd': 'Input.dispatchKeyEvent',
          'params': {
            'type': type,
            'key': space ? ' ' : 'Enter',
            'code': space ? 'Space' : 'Enter',
            'windowsVirtualKeyCode': space ? 32 : 13,
          },
        });
      }
    } else if (step == 'type-discussion-draft') {
      await browser.keyboard.sendKeys('123');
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
