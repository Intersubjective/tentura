import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import '../test/features/beacon_threads/fact_picker_sheet_test.dart'
    show exerciseQuotePicker;
import '../test/features/constellation/ui/constellation_field_hidden_by_you_test.dart'
    show exerciseHiddenFieldRows;

class _BrowserFailureDetails extends FlutterErrorDetails {
  _BrowserFailureDetails(FlutterErrorDetails details)
    : super(exception: details.exception, stack: details.stack);

  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '${exceptionAsString()}\n$stack';
}

Future<void> _dispatchAt(
  WidgetTester tester,
  Finder target,
  Iterable<web.Event> Function(int x, int y) events,
) async {
  expect(target.hitTestable(), findsOneWidget);
  final binding = tester.binding;
  final point = tester.getCenter(target);
  final view = web.document.querySelector('flutter-view')!;
  final bounds = view.getBoundingClientRect();
  final previous = binding.shouldPropagateDevicePointerEvents;
  binding.shouldPropagateDevicePointerEvents = true;
  try {
    for (final event in events(
      (point.dx + bounds.left).round(),
      (point.dy + bounds.top).round(),
    )) {
      view.dispatchEvent(event);
      await tester.pump();
    }
  } finally {
    binding.shouldPropagateDevicePointerEvents = previous;
  }
}

Future<void> _touch(WidgetTester tester, Finder target) =>
    _dispatchAt(tester, target, (x, y) sync* {
      for (final down in [true, false]) {
        yield web.PointerEvent(
          down ? 'pointerdown' : 'pointerup',
          web.PointerEventInit(
            bubbles: true,
            cancelable: true,
            composed: true,
            clientX: x,
            clientY: y,
            buttons: down ? 1 : 0,
            pointerId: 7,
            pointerType: 'touch',
            isPrimary: true,
          ),
        );
      }
    });

Future<void> _wheel(WidgetTester tester, Finder target) =>
    _dispatchAt(tester, target, (x, y) sync* {
      yield web.WheelEvent(
        'wheel',
        web.WheelEventInit(
          bubbles: true,
          cancelable: true,
          composed: true,
          clientX: x,
          clientY: y,
          deltaY: 500,
        ),
      );
    });

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // The profile web build strips Flutter's diagnostic tree.
  final report = reportTestException;
  reportTestException = (details, name) =>
      report(_BrowserFailureDetails(details), name);

  testWidgets(
    'touching a fact from this Request quotes it and dismisses the picker',
    (tester) => exerciseQuotePicker(tester, tapFact: _touch, surfaceSize: null),
  );

  testWidgets(
    'hidden Field rows scroll in the sheet and a tap runs the show action',
    (tester) => exerciseHiddenFieldRows(
      tester,
      locale: const Locale('en'),
      tapAction: _touch,
    ),
  );
}
