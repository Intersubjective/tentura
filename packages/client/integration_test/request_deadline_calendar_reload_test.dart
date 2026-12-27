import 'dart:js_interop';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/geo/data/repository/geo_repository.dart';
import 'package:tentura/features/geo/data/service/google_geocoding_service.dart';
import 'package:tentura/features/geo/data/service/google_places_service.dart';
import 'package:tentura/features/geo/ui/dialog/choose_location_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/main.dart' as app;

import 'support/e2e_test_helpers.dart';

@JS('eval')
external JSAny? _eval(JSString code);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('location picker supports mouse, touch and keyboard', (
    tester,
  ) async {
    const env = Env(googleMapsApiKey: 'test-key');
    final client = MockClient(
      (_) async => http.Response('{"suggestions":[]}', 200),
    );
    GetIt.I.pushNewScope();
    GetIt.I
      ..registerSingleton<Env>(env)
      ..registerSingleton<GeoRepository>(GeoRepository(Logger('location test')))
      ..registerSingleton<GooglePlacesService>(
        GooglePlacesService.withClient(env, client: client),
      )
      ..registerSingleton<GoogleGeocodingService>(GoogleGeocodingService(env));
    addTearDown(GetIt.I.popScope);
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              autofocus: true,
              onPressed: () async => showDialog<void>(
                context: context,
                builder: (_) => ChooseLocationDialog(
                  mapBuilder: (_, _, _, _) => const SizedBox.expand(),
                ),
              ),
              child: const Text('Выбор места'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    final title = find.widgetWithText(AppBar, 'Выбор места');
    await pumpUntilVisible(tester, title);
    // Exercise modal keyboard dismissal before the editable owns the keys.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await pumpSettleBounded(tester);
    expect(find.byType(ChooseLocationDialog), findsNothing);
    await tester.tap(
      find.widgetWithText(TextButton, 'Выбор места'),
      kind: PointerDeviceKind.mouse,
    );
    await pumpUntilVisible(tester, title);
    final search = find.byType(EditableText);
    await tester.tap(search, kind: PointerDeviceKind.mouse);
    await tester.enterText(search, 'Музей');
    await pumpSettleBounded(tester);
    await tester.tap(find.byTooltip('Очистить поиск'));
    await pumpSettleBounded(tester);
    expect(tester.widget<EditableText>(search).controller.text, isEmpty);
    expect(tester.getSize(find.byType(TenturaSearchField)).height, 56);
    await tester.pumpWidget(const SizedBox.shrink());
  });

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
      expect(
        find.descendant(
          of: find.byKey(const Key('BeaconCreate.TimingField')),
          matching: find.text('Choose a date'),
        ),
        findsOneWidget,
      );
      await _openCalendar(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await pumpSettleBounded(tester);
      expect(picker, findsNothing);
      await _openCalendar(tester, kind: PointerDeviceKind.mouse);
      final day = find.descendant(of: picker, matching: find.text('28'));
      await tapAndSettle(tester, day);
      await tapAndSettle(
        tester,
        find.descendant(of: picker, matching: find.text('OK')),
      );
    } finally {
      _restoreCalendarClock();
    }
    await tapAndSettle(tester, find.widgetWithText(FilledButton, 'Save'));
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

Future<void> _openCalendar(
  WidgetTester tester, {
  PointerDeviceKind kind = PointerDeviceKind.touch,
}) async {
  await tester.tap(
    find.byKey(const Key('BeaconCreate.TimingField')),
    kind: kind,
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
