import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:web/web.dart' as web;

import '../test/features/constellation/constellation_field_hidden_by_you_test.dart'
    show exerciseHiddenFieldRows, hiddenFieldRow, withHiddenField;
import '../test/features/constellation/constellation_preview_test.dart'
    show exercisePreviewControls, exercisePreviewFooter;
import '../test/features/phantoms/shared_map_placeholder_actions_test.dart'
    show exerciseHiddenSharedRows;
import '../test/support/field_sheet_checks.dart';
import '../test/support/phone_surface.dart';
import '../test/support/remote_wire_harness.dart';

Future<void> _dispatch(
  WidgetTester tester,
  Offset point,
  Iterable<web.Event> Function(int, int) events,
) async {
  final view = web.document.querySelector('flutter-view')!;
  final bounds = view.getBoundingClientRect();
  final binding = tester.binding;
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

Future<void> _wheel(WidgetTester tester, Offset point, double delta) =>
    _dispatch(tester, point, (x, y) sync* {
      yield web.WheelEvent(
        'wheel',
        web.WheelEventInit(
          bubbles: true,
          cancelable: true,
          composed: true,
          clientX: x,
          clientY: y,
          deltaY: delta,
        ),
      );
    });

Future<void> Function(WidgetTester, Finder) _tap(String device) =>
    (tester, target) {
      if (device == 'touch') return _touch(tester, target);
      expect(target.hitTestable(), findsOneWidget);
      return _dispatch(tester, tester.getCenter(target), (x, y) sync* {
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
              pointerType: device,
              isPrimary: true,
            ),
          );
        }
      });
    };

Future<void> _touch(WidgetTester tester, Finder target) async {
  expect(target.hitTestable(), findsOneWidget);
  final view = web.document.querySelector('flutter-view')!;
  final bounds = view.getBoundingClientRect();
  final point = tester.getCenter(target);
  final x = (point.dx + bounds.left).round();
  final y = (point.dy + bounds.top).round();
  final contacts = <(String, int, int)>[];
  final record = ((web.TouchEvent event) {
    final contact = event.changedTouches.item(0);
    if (event.isTrusted && contact != null) {
      contacts.add((
        event.type,
        contact.clientX.round(),
        contact.clientY.round(),
      ));
    }
  }).toJS;
  final binding = tester.binding as IntegrationTestWidgetsFlutterBinding;
  final previous = binding.shouldPropagateDevicePointerEvents;
  view
    ..addEventListener('touchstart', record, true.toJS)
    ..addEventListener('touchend', record, true.toJS);
  binding.shouldPropagateDevicePointerEvents = true;
  try {
    await binding
        .takeScreenshot('touch-sheet-control', {'x': x, 'y': y})
        .timeout(const Duration(seconds: 15));
    await tester.pump();
    expect(contacts, [('touchstart', x, y), ('touchend', x, y)]);
  } finally {
    view
      ..removeEventListener('touchstart', record, true.toJS)
      ..removeEventListener('touchend', record, true.toJS);
    binding.shouldPropagateDevicePointerEvents = previous;
  }
}

// Profile builds strip Flutter's diagnostic tree; keep browser failures readable.
class _BrowserFailureDetails extends FlutterErrorDetails {
  _BrowserFailureDetails(FlutterErrorDetails details)
    : super(exception: details.exception, stack: details.stack);

  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '${exceptionAsString()}\n$stack';
}

@JS('eval')
external JSFunction _installSessionFixture(JSString source);

void _stubBrowserSession() {
  // The GraphQL fixture uses http.runWithClient. On web the cookie-session
  // endpoint deliberately bypasses package:http and calls window.fetch.
  final restore = _installSessionFixture(
    '''
(() => {
    const fetch = window.fetch;
    window.fetch = function(input, init) {
      if (new URL(input, location.href).pathname === '/api/v2/session/access-token') {
        return Promise.resolve(Response.json({
          subject: 'Uviewer000001', access_token: 'test-token', expires_in: 3600,
        }));
      }
      return fetch.call(this, input, init);
    };
    return () => { window.fetch = fetch; };
  })()'''
        .toJS,
  );
  void restoreSession() {
    restore.callAsFunction();
  }

  addTearDown(restoreSession);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    final view = binding.platformDispatcher.views.single;
    expect(
      view.physicalSize / view.devicePixelRatio,
      kPhoneSurface,
      reason: 'Sheet bounds require a real 375×667 browser viewport.',
    );
  });
  final report = reportTestException;
  reportTestException = (details, name) =>
      report(_BrowserFailureDetails(details), name);
  for (final post in [true, false]) {
    final kind = post ? 'Post' : 'Request';
    for (final height in [167.0, 168.0, 169.0]) {
      testWidgets(
        '$kind body wheel respects the footer boundary at $height',
        (tester) => exercisePreviewFooter(
          tester,
          post: post,
          height: height,
          scroll: _wheel,
          tapAction: _tap('touch'),
        ),
      );
    }
    for (final device in ['mouse', 'touch']) {
      testWidgets(
        '$kind preview phone controls respond to $device at their existing bounds',
        (tester) => exercisePreviewControls(
          tester,
          post: post,
          tapAction: _tap(device),
        ),
      );
    }
  }
  group('Hidden Field sheets', () {
    setUp(_stubBrowserSession);
    for (final device in ['mouse', 'touch']) {
      for (final (row, label) in ['first', 'second'].indexed) {
        testWidgets(
          'Field filter opens and Show restores the $label row with $device',
          (tester) => exerciseHiddenFieldRows(
            tester,
            locale: const Locale('ru'),
            rowIndex: row,
            tapAction: _tap(device),
          ),
        );
        testWidgets(
          'Shared filter opens and Show again restores the $label row with $device',
          (tester) => exerciseHiddenSharedRows(
            tester,
            locale: const Locale('ru'),
            rowIndex: row,
            tapAction: _tap(device),
          ),
        );
      }
    }
    testWidgets(
      'wheeling near the end keeps Field rows visible while loading another page',
      (tester) async {
        await useFieldSheetPhone(tester);
        final nextPage = Completer<Map<String, dynamic>>();
        final firstPage = List.generate(25, hiddenFieldRow);
        await withHiddenField(
          tester,
          (request) async => request.variables['cursor'] == null
              ? {'fieldHiddenItems': firstPage}
              : nextPage.future,
          (sent) async {
            await tester.pumpAndSettle();
            final list = find.descendant(
              of: topBottomSheet,
              matching: find.byType(ListView),
            );
            final trailing = find.text('Post 24');
            final spinner = find.byType(TenturaCircularProgress);
            expect(find.text('Borrow a drill').hitTestable(), findsOneWidget);
            final cursor = firstPage.last['hiddenAt'];
            Iterable<WireSent> pages() =>
                sent.where((request) => request.variables['cursor'] != null);
            expect(pages(), isEmpty);
            final point = tester.getCenter(list);
            final position = tester
                .state<ScrollableState>(
                  find.descendant(
                    of: list,
                    matching: find.byType(Scrollable),
                  ),
                )
                .position;
            // Approach from outside the paging zone. Use small steps at the
            // boundary so a request at 100 px or 300 px cannot pass this check.
            for (var step = 0; step < 32; step++) {
              final endOfFirstPage = position.maxScrollExtent;
              final remaining = endOfFirstPage - position.pixels;
              expect(remaining, greaterThan(200));
              expect(pages(), isEmpty);
              final delta = (remaining - 220).clamp(8.0, 200.0);
              await _wheel(tester, point, delta);
              // Measure against the first page: once paging starts, the
              // trailing spinner itself changes the list's scroll extent.
              final remainingAfter =
                  (pages().isEmpty
                      ? position.maxScrollExtent
                      : endOfFirstPage) -
                  position.pixels;
              if (remainingAfter <= 200) {
                expect(remainingAfter, greaterThanOrEqualTo(192));
                expect(pages(), hasLength(1));
                break;
              }
              expect(
                pages(),
                isEmpty,
                reason: 'Still $remainingAfter px from the end',
              );
            }
            expect(pages(), hasLength(1));
            for (
              var step = 0;
              step < 16 && spinner.hitTestable().evaluate().isEmpty;
              step++
            ) {
              await _wheel(tester, point, 280);
            }
            expect(pages().single.variables, containsPair('cursor', cursor));
            expect(trailing.hitTestable(), findsOneWidget);
            expect(spinner.hitTestable(), findsOneWidget);
            expect(
              tester.getTopLeft(spinner).dy,
              greaterThan(tester.getBottomLeft(trailing).dy),
            );
            nextPage.complete({
              'fieldHiddenItems': [hiddenFieldRow(25)],
            });
            await tester.pumpAndSettle();
            await _wheel(tester, point, 280);
            expect(trailing.hitTestable(), findsOneWidget);
            expect(find.text('Post 25').hitTestable(), findsOneWidget);
            expect(spinner, findsNothing);
            expect(
              sheetPart('FieldHiddenItemsSheetFrame', topBottomSheet),
              findsOneWidget,
            );
          },
          locale: const Locale('ru'),
          tapEntry: _tap('mouse'),
        );
      },
    );
  });
}
