import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_schedule.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/coordinates.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/widget/info_tab.dart';
import 'package:tentura/features/geo/data/repository/geo_repository.dart';
import 'package:tentura/features/geo/data/service/google_geocoding_service.dart';
import 'package:tentura/features/geo/data/service/google_places_service.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'fake_beacon_ports.dart';

Future<void> _scrollToGroupInSheet(WidgetTester tester, String label) async {
  // The sheet's list; the search field (#741) has a Scrollable of its own.
  final scrollable = find
      .descendant(
        of: find.byType(DraggableScrollableSheet),
        matching: find.byType(Scrollable),
      )
      .first;
  await tester.scrollUntilVisible(
    find.text(label),
    200,
    scrollable: scrollable,
  );
  await tester.pumpAndSettle();
}

Future<void> _openRequirementsSheet(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Requirements'));
  await tester.tap(find.text('Requirements'));
  await tester.pumpAndSettle();
}

/// Opens Logistics unless it is open already: with nothing chosen the first
/// group (Logistics) starts open (#741), and a tap there would fold it.
Future<void> _expandLogisticsGroup(WidgetTester tester) async {
  if (find.widgetWithText(FilterChip, 'Transport').evaluate().isNotEmpty) {
    return;
  }
  await tester.ensureVisible(find.text('Logistics'));
  await tester.tap(find.text('Logistics'));
  await tester.pumpAndSettle();
}

Future<void> _dismissRequirementsSheetUnchanged(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
}

void _expectPrimaryFocusOnScope() {
  expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
}

Finder _requirementsInkWell() => find.ancestor(
  of: find.text('Requirements'),
  matching: find.byWidgetPredicate(
    (widget) => widget is InkWell && widget.onTap != null,
  ),
);

Finder _timingFieldInkWell() => find.ancestor(
  of: find.byKey(const Key('BeaconCreate.TimingField')),
  matching: find.byType(InkWell),
);

Finder _descriptionField() =>
    find.byKey(TestIds.key(TestIds.requestDescription));

class _GeoRepositoryMock extends Mock implements GeoRepository {
  // These tests exercise the picker after the device opted in.
  @override
  Future<bool> prepareMaps() async => true;
}

Widget _infoTabHarness(
  BeaconCreateCubit cubit, {
  double width = 800,
  bool responsive = false,
}) {
  return MaterialApp(
    // As in the app: the scope sits above the Navigator, so dialogs see it.
    builder: responsive
        ? (_, child) => TenturaResponsiveScope(child: child!)
        : null,
    locale: const Locale('en'),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    theme: TenturaTheme.light(),
    home: MediaQuery(
      data: MediaQueryData(size: Size(width, 1200)),
      child: Scaffold(
        body: BlocProvider<BeaconCreateCubit>.value(
          value: cubit,
          child: const Form(
            child: InfoTab(key: ValueKey('BeaconCreate.InfoTab')),
          ),
        ),
      ),
    ),
  );
}

void main() {
  late BeaconCreateCubit cubit;

  setUp(() {
    cubit = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(),
      effects: FakeUiEffectPort(),
    );
    GetIt.I.registerSingleton<Env>(
      const Env(googleMapsApiKey: 'test-key'),
    );
  });

  tearDown(() async {
    await cubit.close();
    if (GetIt.I.isRegistered<Env>()) {
      await GetIt.I.unregister<Env>();
    }
  });

  Future<void> scrollToLocationControls(WidgetTester tester) async {
    await tester.scrollUntilVisible(
      find.byKey(const Key('BeaconCreate.LocationRow')),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
  }

  Future<void> openTimingSheet(WidgetTester tester) async {
    await tester.ensureVisible(find.byKey(const Key('BeaconCreate.TimingRow')));
    await tester.tap(find.byKey(const Key('BeaconCreate.TimingRow')));
    await tester.pumpAndSettle();
  }

  testWidgets('event timing mode opens the date range picker', (tester) async {
    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    await openTimingSheet(tester);
    await tester.tap(find.text('Date / period'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.byKey(const Key('BeaconCreate.TimingField')),
    );
    await tester.tap(find.byKey(const Key('BeaconCreate.TimingField')));
    await tester.pumpAndSettle();

    expect(find.byType(DateRangePickerDialog), findsOneWidget);
  });

  // #435: on desktop the period picker took the whole 1280 px window.
  testWidgets('on a wide window the date range picker is dialog-sized', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1280, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _infoTabHarness(cubit, width: 1280, responsive: true),
    );
    await tester.pumpAndSettle();

    await openTimingSheet(tester);
    await tester.tap(find.text('Date / period'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('BeaconCreate.TimingField')),
    );
    await tester.tap(find.byKey(const Key('BeaconCreate.TimingField')));
    await tester.pumpAndSettle();

    final picker = find.byType(DateRangePickerDialog);
    final maxSide = tester.element(picker).tt.contentMaxWidth;
    expect(maxSide, isNotNull);
    final size = tester.getSize(picker);
    expect(size.width, lessThanOrEqualTo(maxSide!));
    expect(size.height, lessThanOrEqualTo(maxSide));
  });

  testWidgets('deadline timing mode opens a single date picker', (
    tester,
  ) async {
    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    await openTimingSheet(tester);
    await tester.tap(find.text('Deadline'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.byKey(const Key('BeaconCreate.TimingField')),
    );
    await tester.tap(find.byKey(const Key('BeaconCreate.TimingField')));
    await tester.pumpAndSettle();

    expect(find.byType(DatePickerDialog), findsOneWidget);
  });

  testWidgets('tap on timing hint text opens the date picker', (tester) async {
    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    await openTimingSheet(tester);
    await tester.tap(find.text('Deadline'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('BeaconCreate.TimingField')));
    await tester.pumpAndSettle();

    expect(find.byType(DatePickerDialog), findsOneWidget);
  });

  test('cubit timing setters write intent-correct nullability', () {
    final start = DateTime(2026, 6, 20);
    final end = DateTime(2026, 6, 23);

    cubit.setDeadline(end);
    expect(cubit.state.startAt, isNull);
    expect(cubit.state.endAt, end);

    cubit.setEventDates(startAt: start, endAt: end);
    expect(cubit.state.startAt, start);
    expect(cubit.state.endAt, end);

    cubit.setEventDates(startAt: start);
    expect(cubit.state.startAt, start);
    expect(cubit.state.endAt, isNull);

    cubit.clearTiming();
    expect(cubit.state.startAt, isNull);
    expect(cubit.state.endAt, isNull);
  });

  test('timing kind switches preserve last valid single and range values', () {
    final start = DateTime(2026, 6, 20);
    final end = DateTime(2026, 6, 23);

    // Pick a range event, then switch to deadline and back: range is restored.
    cubit.setEventDates(startAt: start, endAt: end);
    cubit.setTimingKind(BeaconScheduleKind.deadline);
    expect(cubit.state.startAt, isNull);
    expect(cubit.state.endAt, end);

    cubit.setTimingKind(BeaconScheduleKind.event);
    expect(cubit.state.startAt, start);
    expect(cubit.state.endAt, end);

    // Switching to "no date" must not erase cached values.
    cubit.setTimingKind(BeaconScheduleKind.none);
    expect(cubit.state.startAt, isNull);
    expect(cubit.state.endAt, isNull);

    cubit.setTimingKind(BeaconScheduleKind.event);
    expect(cubit.state.startAt, start);
    expect(cubit.state.endAt, end);

    // Switching from deadline to event promotes single-date when no cached range.
    final single = DateTime(2026, 7, 1);
    final fresh = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(),
      effects: FakeUiEffectPort(),
    );
    addTearDown(fresh.close);
    fresh.setDeadline(single);
    fresh.setTimingKind(BeaconScheduleKind.event);
    expect(fresh.state.startAt, single);
    expect(fresh.state.endAt, isNull);
  });

  test('edit load seeds caches for timing kind switches', () async {
    final now = DateTime.utc(2026, 7, 1);
    final start = DateTime.utc(2026, 7, 10);
    final end = DateTime.utc(2026, 7, 12);
    final beacon = Beacon(
      createdAt: now,
      updatedAt: now,
      id: 'b-edit',
      title: 'Edit me',
      status: BeaconStatus.open,
      startAt: start,
      endAt: end,
    );
    final editCubit = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(
        beacons: FakeBeaconWritePort(beacon: beacon),
      ),
      effects: FakeUiEffectPort(),
    );
    addTearDown(editCubit.close);

    await editCubit.loadEdit('b-edit');
    expect(editCubit.state.startAt, start);
    expect(editCubit.state.endAt, end);

    editCubit.setTimingKind(BeaconScheduleKind.deadline);
    expect(editCubit.state.startAt, isNull);
    expect(editCubit.state.endAt, end);

    editCubit.setTimingKind(BeaconScheduleKind.event);
    expect(editCubit.state.startAt, start);
    expect(editCubit.state.endAt, end);
  });

  testWidgets('timing mode changes preserve unrelated form fields', (
    tester,
  ) async {
    const titleText = 'Weekend move';
    const descriptionText = 'Need help moving furniture this weekend';

    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), titleText);
    await tester.enterText(find.byType(TextFormField).at(1), descriptionText);
    await tester.pump();

    expect(cubit.state.title, titleText);
    expect(cubit.state.description, descriptionText);

    await openTimingSheet(tester);
    await tester.tap(find.text('Deadline'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Date / period'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('No date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(cubit.state.title, titleText);
    expect(cubit.state.description, descriptionText);
    expect(find.text(descriptionText), findsOneWidget);
  });

  testWidgets('cubit date updates preserve unrelated form fields', (
    tester,
  ) async {
    const descriptionText = 'Need a volunteer to water plants';

    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(1), descriptionText);
    await tester.pump();

    cubit.setDeadline(DateTime(2026, 7));
    await tester.pump();
    cubit.clearTiming();
    await tester.pump();
    cubit.setEventDates(startAt: DateTime(2026, 7, 2));
    await tester.pump();

    expect(cubit.state.description, descriptionText);
    expect(find.text(descriptionText), findsOneWidget);
  });

  testWidgets('tapping location field opens choose location dialog', (
    tester,
  ) async {
    final geo = _GeoRepositoryMock();
    when(geo.myCoordinates).thenReturn(null);

    GetIt.I.registerSingleton<GeoRepository>(geo);
    GetIt.I.registerSingleton<GooglePlacesService>(
      GooglePlacesService(const Env(googleMapsApiKey: 'test-key')),
    );
    GetIt.I.registerSingleton<GoogleGeocodingService>(
      GoogleGeocodingService(const Env(googleMapsApiKey: 'test-key')),
    );

    addTearDown(() async {
      if (GetIt.I.isRegistered<GeoRepository>()) {
        await GetIt.I.unregister<GeoRepository>();
      }
      if (GetIt.I.isRegistered<GooglePlacesService>()) {
        await GetIt.I.unregister<GooglePlacesService>();
      }
      if (GetIt.I.isRegistered<GoogleGeocodingService>()) {
        await GetIt.I.unregister<GoogleGeocodingService>();
      }
    });

    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    await scrollToLocationControls(tester);
    await tester.tap(find.byKey(const Key('BeaconCreate.LocationRow')));
    await tester.pumpAndSettle();

    expect(find.text('Location picker'), findsOneWidget);
  });

  testWidgets('location field is hidden when maps key is not configured', (
    tester,
  ) async {
    await GetIt.I.unregister<Env>();
    GetIt.I.registerSingleton<Env>(const Env());

    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('BeaconCreate.LocationField')), findsNothing);
    expect(find.byKey(const Key('BeaconCreate.LocationRow')), findsNothing);
  });

  testWidgets('location clear button clears coords without opening map', (
    tester,
  ) async {
    const coords = Coordinates(lat: 1, long: 2);
    cubit.setLocation(coords, 'Test place');
    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    expect(cubit.state.coordinates, coords);

    await scrollToLocationControls(tester);
    await tester.tap(find.byKey(const Key('BeaconCreate.LocationClearButton')));
    await tester.pumpAndSettle();

    expect(cubit.state.coordinates, isNull);
    expect(cubit.state.location, isEmpty);
    expect(find.text('Location picker'), findsNothing);
  });

  testWidgets('coordinates without a resolved name show a clear placeholder', (
    tester,
  ) async {
    const coords = Coordinates(lat: 52.358, long: 4.881);
    cubit.setLocation(coords, '');
    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    await scrollToLocationControls(tester);

    // Must not leak raw coordinates as the displayed location name.
    expect(find.text('(52.358, 4.881)'), findsNothing);
    expect(find.text('Pinned location (no address found)'), findsOneWidget);
    // Persisted addressLabel stays empty rather than storing the placeholder.
    expect(cubit.state.location, isEmpty);
  });

  testWidgets('removing a requirement updates the named summary', (
    tester,
  ) async {
    cubit.setNeeds({'money', 'transport'});
    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    expect(cubit.state.needs, {'money', 'transport'});
    // The row names the picks rather than counting them.
    expect(find.text('Money, Transport'), findsOneWidget);

    await _openRequirementsSheet(tester);
    await _scrollToGroupInSheet(tester, 'Resources');
    await tester.tap(find.text('Resources'));
    await tester.pumpAndSettle();
    final money = find.widgetWithText(FilterChip, 'Money');
    await tester.ensureVisible(money);
    await tester.pumpAndSettle();
    await tester.tap(money);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(cubit.state.needs, {'transport'});
    expect(find.text('Transport'), findsWidgets);
  });

  testWidgets('requirements sheet shows icon hint copy', (tester) async {
    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    await _openRequirementsSheet(tester);

    expect(
      find.text(
        'Selected requirements appear as icons in the request form.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('requirements sheet closes without confirm when unchanged', (
    tester,
  ) async {
    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    await _openRequirementsSheet(tester);
    expect(find.byType(DraggableScrollableSheet), findsOneWidget);

    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    expect(find.byType(DraggableScrollableSheet), findsNothing);
  });

  testWidgets('requirements sheet confirms before discarding changes', (
    tester,
  ) async {
    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    await _openRequirementsSheet(tester);
    await _expandLogisticsGroup(tester);
    await tester.tap(find.widgetWithText(FilterChip, 'Transport'));
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    expect(find.text('Discard selections?'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(TenturaConfirmDialog),
        matching: find.text('Cancel'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(DraggableScrollableSheet), findsOneWidget);
    expect(cubit.state.needs, isEmpty);

    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();

    expect(find.byType(DraggableScrollableSheet), findsNothing);
    expect(cubit.state.needs, isEmpty);
  });

  testWidgets('requirements sheet save applies selection', (tester) async {
    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    await _openRequirementsSheet(tester);
    await _expandLogisticsGroup(tester);
    await tester.tap(find.widgetWithText(FilterChip, 'Transport'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.byType(DraggableScrollableSheet), findsNothing);
    expect(cubit.state.needs, contains('transport'));
  });

  testWidgets('requirements sheet save preserves unrelated form fields', (
    tester,
  ) async {
    const titleText = 'Weekend move';
    const descriptionText = 'Need help moving furniture this weekend';

    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), titleText);
    await tester.enterText(find.byType(TextFormField).at(1), descriptionText);
    await tester.pump();

    await _openRequirementsSheet(tester);
    await _expandLogisticsGroup(tester);
    await tester.tap(find.widgetWithText(FilterChip, 'Transport'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(cubit.state.title, titleText);
    expect(cubit.state.description, descriptionText);
    expect(cubit.state.needs, contains('transport'));
    expect(find.text(descriptionText), findsOneWidget);
  });

  testWidgets('requirements sheet expands the tapped capability group', (
    tester,
  ) async {
    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    await _openRequirementsSheet(tester);

    expect(find.widgetWithText(FilterChip, 'Calls'), findsNothing);
    expect(find.widgetWithText(FilterChip, 'Tech help'), findsNothing);

    await _scrollToGroupInSheet(tester, 'Technical');
    await tester.tap(find.text('Technical'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(FilterChip, 'Tech help'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'Calls'), findsNothing);
  });

  testWidgets('requirements sheet escape closes when unchanged', (
    tester,
  ) async {
    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    await _openRequirementsSheet(tester);
    expect(find.byType(DraggableScrollableSheet), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byType(DraggableScrollableSheet), findsNothing);
  });

  testWidgets('picker InkWells are not keyboard-focusable', (tester) async {
    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();

    expect(
      tester.widget<InkWell>(_requirementsInkWell().first).canRequestFocus,
      isFalse,
    );

    await openTimingSheet(tester);
    await tester.tap(find.text('Deadline'));
    await tester.pumpAndSettle();

    expect(
      tester.widget<InkWell>(_timingFieldInkWell().first).canRequestFocus,
      isFalse,
    );
  });

  testWidgets(
    'requirements dismiss clears stale focus; description accepts keys after one tap',
    (tester) async {
      await tester.pumpWidget(_infoTabHarness(cubit));
      await tester.pumpAndSettle();

      const before = 'before overlay';
      await tester.enterText(_descriptionField(), before);
      await tester.pump();

      await _openRequirementsSheet(tester);
      await _dismissRequirementsSheetUnchanged(tester);
      _expectPrimaryFocusOnScope();

      const afterOverlay = 'typed after one tap';
      await tester.tap(_descriptionField());
      await tester.pump();
      await tester.enterText(_descriptionField(), afterOverlay);
      await tester.pump();

      expect(cubit.state.description, afterOverlay);
    },
  );

  testWidgets(
    'date picker dismiss clears stale focus; description accepts keys after one tap',
    (tester) async {
      await tester.pumpWidget(_infoTabHarness(cubit));
      await tester.pumpAndSettle();

      const before = 'before date picker';
      await tester.enterText(_descriptionField(), before);
      await tester.pump();

      await openTimingSheet(tester);
      await tester.tap(find.text('Deadline'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('BeaconCreate.TimingField')));
      await tester.pumpAndSettle();
      final datePicker = find.byType(DatePickerDialog);
      expect(datePicker, findsOneWidget);
      await tester.tap(
        find.descendant(
          of: datePicker,
          matching: find.widgetWithText(TextButton, 'Cancel'),
        ),
      );
      await tester.pumpAndSettle();
      // Close timing sheet if still open (date picker was stacked above it).
      if (find.text('When?').evaluate().isNotEmpty) {
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
      }
      _expectPrimaryFocusOnScope();

      const afterPicker = 'typed after date picker';
      await tester.ensureVisible(_descriptionField());
      await tester.tap(_descriptionField());
      await tester.pump();
      await tester.enterText(_descriptionField(), afterPicker);
      await tester.pump();

      expect(cubit.state.description, afterPicker);
    },
  );

  testWidgets('compact shows optional summary rows instead of inline timing', (
    tester,
  ) async {
    await tester.pumpWidget(_infoTabHarness(cubit, width: 390));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('BeaconCreate.TimingRow')), findsOneWidget);
    expect(find.byKey(const Key('BeaconCreate.CoverRow')), findsOneWidget);
    expect(
      find.byKey(const Key('BeaconCreate.RequirementsRow')),
      findsOneWidget,
    );
    expect(find.text('Date / period'), findsNothing);

    await tester.tap(find.byKey(const Key('BeaconCreate.TimingRow')));
    await tester.pumpAndSettle();

    expect(find.text('Date / period'), findsOneWidget);
    await tester.tap(find.text('Deadline'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('BeaconCreate.TimingField')));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
  });

  testWidgets('compact images row opens the gallery sheet', (tester) async {
    await tester.pumpWidget(_infoTabHarness(cubit, width: 390));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('BeaconCreate.CoverRow')));
    await tester.pumpAndSettle();

    expect(find.text('Add images'), findsOneWidget);
  });

  testWidgets('openImagesInitially opens the images sheet on compact', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 1200)),
          child: Scaffold(
            body: BlocProvider<BeaconCreateCubit>.value(
              value: cubit,
              child: const Form(
                child: InfoTab(openImagesInitially: true),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Add images'), findsOneWidget);
  });
}
