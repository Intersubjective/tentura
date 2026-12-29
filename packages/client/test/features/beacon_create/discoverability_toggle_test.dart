import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_discoverability_control.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/widget/info_tab.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../support/settings_switch_semantics_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'fake_beacon_ports.dart';

final _l10n = L10nEn();

Widget _infoTabHarness(
  BeaconCreateCubit cubit, {
  Size size = const Size(800, 1200),
  TextScaler textScaler = TextScaler.noScaling,
}) {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    theme: TenturaTheme.light(),
    home: MediaQuery(
      data: MediaQueryData(size: size, textScaler: textScaler),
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

Future<void> _scrollToDiscoverabilityToggle(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.byKey(TestIds.key(TestIds.requestDiscoverableToggle)),
    120,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

Widget _controlHarness({
  required bool isAuthor,
  required bool isDiscoverable,
  ValueChanged<bool>? onChanged,
}) {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    theme: TenturaTheme.light(),
    home: Scaffold(
      body: BeaconDiscoverabilityControl(
        isAuthor: isAuthor,
        isDiscoverable: isDiscoverable,
        onChanged: onChanged ?? (_) {},
      ),
    ),
  );
}

/// Only the current state is explained; the switch itself shows there is an
/// alternative (UI review #216 — two paragraphs under one switch was noise).
void _expectOnlyExplanation({required bool discoverable}) {
  expect(
    find.text(_l10n.requestDiscoverableOn),
    discoverable ? findsOneWidget : findsNothing,
  );
  expect(
    find.text(_l10n.requestDiscoverableOff),
    discoverable ? findsNothing : findsOneWidget,
  );
}

void main() {
  setUp(() {
    GetIt.I.registerSingleton<Env>(
      const Env(googleMapsApiKey: 'test-key'),
    );
  });

  tearDown(() async {
    if (GetIt.I.isRegistered<Env>()) {
      await GetIt.I.unregister<Env>();
    }
  });

  testWidgets('new request defaults discoverability on', (tester) async {
    final write = FakeBeaconWritePort();
    final cubit = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(beacons: write),
      effects: FakeUiEffectPort(),
    );
    addTearDown(cubit.close);

    expect(cubit.state.isDiscoverable, isTrue);

    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();
    await _scrollToDiscoverabilityToggle(tester);

    final toggle = find.byKey(TestIds.key(TestIds.requestDiscoverableToggle));
    expect(toggle, findsOneWidget);
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    _expectOnlyExplanation(discoverable: true);
    expect(
      tester.widget<SwitchListTile>(toggle).subtitle,
      isA<Text>().having(
        (t) => t.data,
        'subtitle',
        _l10n.requestDiscoverableOn,
      ),
    );
  });

  testWidgets('toggling off round-trips through beaconUpdate on saveEdit', (
    tester,
  ) async {
    final write = FakeBeaconWritePort(
      beacon: Beacon.empty.copyWith(
        id: 'B-edit',
        status: BeaconStatus.open,
        author: const Profile(id: 'author-1'),
      ),
    );
    final cubit = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(beacons: write),
      effects: FakeUiEffectPort(),
      editBeaconIdToLoad: 'B-edit',
    );
    addTearDown(cubit.close);

    await cubit.stream.firstWhere((s) => s.editId == 'B-edit');
    cubit
      ..setTitle('Need a piano moved')
      ..setDescription('Two flights of stairs, this weekend.');

    await tester.pumpWidget(_infoTabHarness(cubit));
    await tester.pumpAndSettle();
    await _scrollToDiscoverabilityToggle(tester);

    await tester.tap(
      find.byKey(TestIds.key(TestIds.requestDiscoverableToggle)),
    );
    await tester.pumpAndSettle();
    expect(cubit.state.isDiscoverable, isFalse);
    _expectOnlyExplanation(discoverable: false);
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(TestIds.key(TestIds.requestDiscoverableToggle)),
          )
          .subtitle,
      isA<Text>().having(
        (t) => t.data,
        'subtitle',
        _l10n.requestDiscoverableOff,
      ),
    );

    await cubit.saveEdit(context: 'c', navigateBack: false);

    expect(write.updatedFields, hasLength(1));
    expect(write.updatedFields.single.isDiscoverable, isFalse);
  });

  testWidgets('only the current state is explained', (
    tester,
  ) async {
    await tester.pumpWidget(
      _controlHarness(isAuthor: true, isDiscoverable: true),
    );
    await tester.pumpAndSettle();

    _expectOnlyExplanation(discoverable: true);
    expect(
      find.byKey(TestIds.key(TestIds.requestDiscoverableToggle)),
      findsOneWidget,
    );
  });

  testWidgets(
    'assistive technology sees one named switch for discoverability',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          _controlHarness(isAuthor: true, isDiscoverable: true),
        );
        await tester.pumpAndSettle();
        final row = find.byKey(TestIds.key(TestIds.requestDiscoverableToggle));
        expectSingleNamedSwitch(
          tester,
          control: find.descendant(of: row, matching: find.byType(Switch)),
          label: find.text(_l10n.requestDiscoverableLabel),
          name: _l10n.requestDiscoverableLabel,
          value: true,
        );
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('control is absent for non-authors', (tester) async {
    await tester.pumpWidget(
      _controlHarness(isAuthor: false, isDiscoverable: true),
    );
    await tester.pumpAndSettle();

    expect(find.text(_l10n.requestDiscoverableOn), findsNothing);
    expect(find.text(_l10n.requestDiscoverableOff), findsNothing);
    expect(
      find.byKey(TestIds.key(TestIds.requestDiscoverableToggle)),
      findsNothing,
    );
  });

  testWidgets(
    'compact + large text scale still reaches toggle and its explanation',
    (tester) async {
      final write = FakeBeaconWritePort();
      final cubit = BeaconCreateCubit(
        beaconCreateCase: buildBeaconCreateCase(beacons: write),
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);

      await tester.pumpWidget(
        _infoTabHarness(
          cubit,
          size: const Size(360, 760),
          textScaler: const TextScaler.linear(2),
        ),
      );
      await tester.pumpAndSettle();
      await _scrollToDiscoverabilityToggle(tester);

      expect(
        find.byKey(TestIds.key(TestIds.requestDiscoverableToggle)),
        findsOneWidget,
      );
      _expectOnlyExplanation(discoverable: true);
    },
  );
}
