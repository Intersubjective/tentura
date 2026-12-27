import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/entity/beacon_schedule.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/widget/image_tab.dart';
import 'package:tentura/features/beacon_create/ui/widget/info_tab.dart';
import 'package:tentura/features/geo/ui/dialog/choose_location_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'fake_beacon_ports.dart';

const _locale = Locale('ru');
const _maps = Env(googleMapsApiKey: 'test-key');
const _noMaps = Env(googleMapsApiKey: '');
const _draftId = 'Bdraft000001';
const _place = 'Парк Горького';
const _date = '2026-06-01T12:00:00Z';
const _emptyOffers = {
  '__typename': 'beacon_help_offer_aggregate',
  'aggregate': null,
};
const _draftResponse = {
  '__typename': 'query_root',
  'blocked_request_author': <Object>[],
  'beacon_by_pk': {
    '__typename': 'beacon',
    'id': _draftId,
    'title': 'Принести лестницу',
    'description': 'Нужна лестница для работы в парке.',
    'needs': '',
    'tags': '',
    'lat': 55.73,
    'long': 37.60,
    'address_label': _place,
    'created_at': _date,
    'updated_at': _date,
    'status': 3,
    'kind': 0,
    'forward_policy': 1,
    'cover_source': 0,
    'viewer_can_forward': true,
    'is_discoverable': true,
    'author': {
      '__typename': 'user',
      'id': 'Uviewer000001',
      'display_name': 'Алиса',
      'description': '',
    },
    'beacon_images': <Object>[],
    'post_draft_attachments': <Object>[],
    'active_help_offers': <Object>[],
    'participant_help_offers': <Object>[],
    'admitted_helpers': <Object>[],
    'help_offers_aggregate': _emptyOffers,
    'unanswered_help_offers': _emptyOffers,
    'admitted_helpers_aggregate': _emptyOffers,
  },
};

Finder _row(String name) => find.byKey(Key('BeaconCreate.${name}Row'));
Finder _inside(Finder row, Finder child) =>
    find.descendant(of: row, matching: child);
Finder _chevron(Finder row) => _inside(row, find.byIcon(Icons.chevron_right));

class _SheetObserver extends NavigatorObserver {
  int opened = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute<dynamic>) opened++;
  }
}

Future<void> _pumpEditor(
  WidgetTester tester,
  BeaconCreateCubit cubit, {
  Env env = _maps,
  NavigatorObserver? observer,
}) async {
  GetIt.I.registerSingleton<Env>(env);
  tester.view
    ..physicalSize = const Size(375, 667)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      builder: (_, child) => TenturaResponsiveScope(child: child!),
      locale: _locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      navigatorObservers: [?observer],
      home: Scaffold(
        body: BlocProvider<BeaconCreateCubit>.value(
          value: cubit,
          child: const Form(child: InfoTab()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapRow(WidgetTester tester, Finder row) async {
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  await tester.tap(row);
}

void main() {
  final l10n = lookupL10n(_locale);

  tearDown(() => GetIt.I.reset());

  BeaconCreateCubit freshDraft({FakeBeaconWritePort? write}) {
    final cubit = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(beacons: write),
      effects: FakeUiEffectPort(),
    );
    addTearDown(cubit.close);
    return cubit;
  }

  for (final (label, env) in [
    ('with Maps', _maps),
    ('without Maps', _noMaps),
  ]) {
    testWidgets('Details navigation keys share one menu surface $label', (
      tester,
    ) async {
      await _pumpEditor(tester, freshDraft(), env: env);
      final mapsConfigured = env.isGoogleMapsConfigured;
      expect(_row('Location'), mapsConfigured ? findsOneWidget : findsNothing);
      final values = [
        ('Timing', l10n.beaconCreateTimingAnytime),
        ('Requirements', l10n.beaconRequirementsNone),
        ('Cover', l10n.beaconCreateImagesNone),
        if (mapsConfigured) ('Location', l10n.beaconCreatePlaceNone),
      ];
      for (final (name, value) in values) {
        expect(_inside(_row(name), find.text(value)), findsOneWidget);
      }

      final timing = _row('Timing');
      final group = find.ancestor(
        of: timing,
        matching: find.byType(TenturaMenuGroup),
      );
      expect(group, findsOneWidget);
      for (final (name, _) in values) {
        final row = _row(name);
        expect(tester.widget(row), isA<TenturaMenuTile>());
        expect(_inside(group, row), findsOneWidget);
        expect(_chevron(row), findsOneWidget);
      }
      final borderColor = tester.element(timing).tt.borderSubtle;
      expect(
        find.ancestor(
          of: timing,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).border ==
                    Border.all(color: borderColor),
          ),
        ),
        findsNothing,
      );
    });
  }

  testWidgets(
    'Requirements changes from muted empty copy to a filled summary',
    (
      tester,
    ) async {
      await _pumpEditor(tester, freshDraft());
      final timing = _row('Timing');
      final requirements = _row('Requirements');
      final tt = tester.element(requirements).tt;
      Color? valueColor(Finder row, String value) =>
          tester.widget<Text>(_inside(row, find.text(value))).style?.color;

      expect(valueColor(timing, l10n.beaconCreateTimingAnytime), tt.textMuted);
      final empty = valueColor(requirements, l10n.beaconRequirementsNone);
      expect(empty, tt.textMuted);

      await _tapRow(tester, requirements);
      await tester.pumpAndSettle();
      expect(find.byType(TenturaSearchField), findsOneWidget);
      expect(
        tester
            .widget<TenturaSheetHeader>(find.byType(TenturaSheetHeader))
            .title,
        l10n.beaconRequirementsTitle,
      );
      final tag = CapabilityTag.transport;
      final chip = find.byKey(TestIds.key(TestIds.capabilityChip(tag.slug)));
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, l10n.buttonSave));
      await tester.pumpAndSettle();

      final filled = valueColor(requirements, tag.labelOf(l10n));
      expect(filled, tt.text);
      expect(filled, isNot(empty));
      expect(tester.widget(requirements), isA<TenturaMenuTile>());
    },
  );

  testWidgets(
    'Details rows open their sheets and fast taps open Timing once',
    (
      tester,
    ) async {
      final save = Completer<void>();
      final cubit = freshDraft(write: FakeBeaconWritePort()..createHold = save)
        ..setTitle('Принести лестницу')
        ..setDescription('Нужна лестница для работы в парке.');
      final sheets = _SheetObserver();
      await _pumpEditor(tester, cubit, observer: sheets);
      final timing = _row('Timing');
      await _tapRow(tester, timing);
      await tester.tap(timing);
      await tester.pump();
      final controls = find.byType(
        SegmentedButton<BeaconScheduleKind>,
        skipOffstage: false,
      );
      expect(controls, findsNothing);
      expect(sheets.opened, 0);
      save.complete();
      await tester.pumpAndSettle();
      expect(controls, findsOneWidget);
      expect(
        tester
            .widget<TenturaSheetHeader>(find.byType(TenturaSheetHeader))
            .title,
        l10n.beaconTimingWhenTitle,
      );
      expect(sheets.opened, 1, reason: 'Two taps must push one Timing overlay');
      await tester.tap(find.byTooltip(l10n.buttonClose));
      await tester.pumpAndSettle();
      expect(controls, findsNothing);
      expect(
        sheets.opened,
        1,
        reason: 'Dismissal must not reveal a queued overlay',
      );

      final requirements = _row('Requirements');
      await _tapRow(tester, requirements);
      await tester.pumpAndSettle();
      expect(find.byType(TenturaSearchField), findsOneWidget);
      expect(sheets.opened, 2);
      await tester.tap(find.byTooltip(l10n.buttonClose));
      await tester.pumpAndSettle();
      expect(find.byType(TenturaSearchField), findsNothing);

      final cover = _row('Cover');
      await _tapRow(tester, cover);
      await tester.pumpAndSettle();
      expect(find.text(l10n.beaconCoverTitle), findsOneWidget);
      expect(
        tester
            .widget<TenturaSheetHeader>(find.byType(TenturaSheetHeader))
            .title,
        l10n.beaconCreateCoverRow,
      );
      expect(
        tester.getRect(find.byType(ImageTab)).bottom -
            tester.getRect(find.byType(TenturaSheetHeader)).top,
        lessThan(667 / 2),
        reason: 'With no images the sheet is only as tall as its rows',
      );
      expect(sheets.opened, 3);
      for (final row in [timing, requirements, cover]) {
        expect(tester.widget(row), isA<TenturaMenuTile>());
      }
    },
  );

  testWidgets('a saved location shows a clear action beside its chevron', (
    tester,
  ) async {
    final sent = <WireSent>[];
    final cubit = (await tester.runAsync(() async {
      final sync = buildTestRealtimeSync();
      late BeaconCreateCubit loaded;
      try {
        await withRemoteWire({'BeaconFetchById': _draftResponse}, sent, (
          remote,
        ) async {
          loaded = BeaconCreateCubit(
            beaconCreateCase: buildBeaconCreateCase(
              beacons: BeaconRepository(remote, sync.port),
            ),
            effects: FakeUiEffectPort(),
          );
          addTearDown(loaded.close);
          await loaded.loadDraft(_draftId).timeout(const Duration(seconds: 10));
        });
      } finally {
        await sync.port.dispose();
      }
      return loaded;
    }))!;
    expect(sent.single.operationName, 'BeaconFetchById');
    await _pumpEditor(tester, cubit);

    final location = _row('Location');
    final clear = _inside(
      location,
      find.byKey(const Key('BeaconCreate.LocationClearButton')),
    );
    expect(_inside(location, find.text(_place)), findsOneWidget);
    expect(clear, findsOneWidget);
    await tester.ensureVisible(location);
    await tester.pumpAndSettle();
    final hadChevron = _chevron(location).evaluate().length;
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(
      _inside(location, find.text(l10n.beaconCreatePlaceNone)),
      findsOneWidget,
    );
    expect(_inside(location, find.text(_place)), findsNothing);
    expect(clear, findsNothing);
    expect(find.byType(ChooseLocationDialog), findsNothing);
    expect(tester.takeException(), isNull);
    expect(hadChevron, 1);
    expect(_chevron(location), findsOneWidget);
  });
}
