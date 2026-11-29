import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/main.dart' as app;

import 'support/e2e_test_helpers.dart';

@JS('eval')
external JSAny? _eval(JSString code);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a saved deadline reopens on the selected calendar day', (
    tester,
  ) async {
    await launchApp(app.main);
    final fixture = await bootstrapFixture(runId: uniqueRunId('deadline-day'));
    await loginAs(tester, fixture.authorEmail);
    final id = await createPublishedBeacon(title: 'Tools for the repair');
    final edit = '$kPathBeaconNew?$kQueryBeaconEditId=$id';
    final save = find.byKey(const Key('BeaconEdit.SaveChangesButton'));
    final picker = find.byType(DatePickerDialog);

    await goToPath(tester, edit);
    await pumpUntilVisible(tester, save);
    _setCalendarClock();
    try {
      await _openTiming(tester);
      await tapAndSettle(tester, find.text('Deadline').hitTestable());
      await _openCalendar(tester);
      final day = find.descendant(of: picker, matching: find.text('28'));
      await tapAndSettle(tester, day);
      await tapAndSettle(
        tester,
        find.descendant(of: picker, matching: find.text('OK')),
      );
    } finally {
      _restoreCalendarClock();
    }
    await tapAndSettle(tester, find.widgetWithText(FilledButton, 'OK'));
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    await tapAndSettle(tester, save);
    await pumpUntil(
      tester,
      () => !finderHasMatch(save),
      label: 'saving the Request closes the editor',
      timeout: const Duration(seconds: 12),
    );

    // Reopen the editor after it was disposed so the date comes from the
    // server, rather than the earlier date-picker state.
    await goToPath(tester, edit);
    await pumpUntilVisible(tester, save);
    _setCalendarClock();
    try {
      await _openTiming(tester);
      await _openCalendar(tester);
      final initial = tester.widget<DatePickerDialog>(picker).initialDate!;
      expect((initial.year, initial.month, initial.day), (2026, 11, 28));
    } finally {
      _restoreCalendarClock();
    }
  });
}

Future<void> _openTiming(WidgetTester tester) async {
  final timing = find.byKey(const Key('BeaconCreate.TimingRow'));
  await tester.ensureVisible(timing);
  await tapAndSettle(tester, timing);
}

Future<void> _openCalendar(WidgetTester tester) async {
  await tapAndSettle(
    tester,
    find.byKey(const Key('BeaconCreate.TimingField')),
  );
  await pumpUntilVisible(tester, find.byType(DatePickerDialog));
}

void _setCalendarClock() {
  // Offset the browser clock during calendar interaction only. The real time
  // still ticks for browser timers, and authentication runs on the real clock.
  _eval(
    '''
(() => {
  const NativeDate = globalThis.Date;
  const offset = NativeDate.parse('2026-11-16T10:00:00Z') - NativeDate.now();
  globalThis.requestDeadlineRestoreDate = () => { globalThis.Date = NativeDate; };
  globalThis.Date = class extends NativeDate {
    constructor(...args) {
      super(...(args.length ? args : [NativeDate.now() + offset]));
    }
    static now() { return NativeDate.now() + offset; }
  };
})()
'''
        .toJS,
  );
  expect(DateTime.now().year, 2026);
  expect(DateTime.now().month, 11);
  expect(DateTime.now().day, 16);
  expect(DateTime.now().timeZoneOffset, const Duration(hours: 1));
}

void _restoreCalendarClock() {
  _eval(
    '''
globalThis.requestDeadlineRestoreDate();
delete globalThis.requestDeadlineRestoreDate;
'''
        .toJS,
  );
}
