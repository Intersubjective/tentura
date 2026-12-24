import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_capabilities.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_lobby/domain/use_case/beacon_lobby_case.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_child_requests_section.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_sections.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../beacon_lobby/fake_lobby_port.dart';
import 'beacon_view_screen_harness.dart';

const _longDescription =
    'Bring gloves.\nMeet at the gate.\nCollect tools.\n'
    'Clear the path.\nPlant the beds.\nWater each row.\nReturn the tools.';
final _about = find.byType(BeaconHudEssenceSection);
Finder _in(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

Future<void> _pumpRequest(
  WidgetTester tester, {
  Size size = kBeaconViewHarnessCompact,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  TextScaler scale = TextScaler.noScaling,
}) async {
  final author = beaconViewHarnessAuthorState();
  final hierarchy = createBeaconViewHarnessHierarchyCubit(
    author.beacon.id,
    capabilities: const BeaconHierarchyCapabilities(
      canListChildren: true,
      canCreateChild: true,
    ),
  );
  addTearDown(hierarchy.close);
  await pumpBeaconViewHarness(
    tester,
    size: size,
    brightness: brightness,
    locale: locale,
    textScaler: scale,
    viewTab: 'now',
    hierarchyCubit: hierarchy,
    beaconState: author.copyWith(
      beacon: author.beacon.copyWith(
        description: _longDescription,
        accessLevel: BeaconAccessLevel.author,
      ),
    ),
    threadsState: beaconViewHarnessThreadsState(),
    afterGetItRegistered: () {
      final sync = FakeRealtimeSyncPort();
      addTearDown(sync.dispose);
      GetIt.I.registerSingleton<BeaconLobbyCase>(
        lobbyCaseFor(
          FakeLobbyPort(
            viewerId: kBeaconViewHarnessAuthorId,
            authorId: kBeaconViewHarnessAuthorId,
          ),
          sync,
        ),
      );
      addTearDown(() => GetIt.I.unregister<BeaconLobbyCase>());
    },
  );
  await tester.pumpAndSettle();
}

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  for (final (size, brightness, locale, scale) in [
    for (final size in [const Size(390, 844), const Size(1440, 900)])
      for (final brightness in Brightness.values)
        (size, brightness, const Locale('en'), TextScaler.noScaling),
    (
      const Size(375, 667),
      Brightness.light,
      const Locale('ru'),
      const TextScaler.linear(1.3),
    ),
  ]) {
    testWidgets(
      'Request cards fit at ${size.width.toInt()}×${size.height.toInt()} in ${brightness.name} ${locale.languageCode}',
      (tester) async {
        await _pumpRequest(
          tester,
          size: size,
          brightness: brightness,
          locale: locale,
          scale: scale,
        );
        final l10n = lookupL10n(locale);
        final questions = find.byKey(BeaconLobbyEntryRow.entryKey);
        final child = find.byType(BeaconChildRequestsSection);
        final overview = _in(
          find.byType(BeaconNowSurface),
          find.byType(Scrollable),
        ).first;
        for (final (card, content) in [
          (questions, find.text(l10n.beaconLobbyTitle)),
          (
            child,
            find.text(locale.languageCode == 'ru' ? 'Создать' : 'Create'),
          ),
          (
            _about,
            find.byWidgetPredicate(
              (w) =>
                  w is TenturaSectionHeader &&
                  w.label == l10n.beaconHudEssenceLabel,
            ),
          ),
        ]) {
          await tester.scrollUntilVisible(card, 100, scrollable: overview);
          await tester.pumpAndSettle();
          expect(card, findsOneWidget);
          expect(_in(card, content), findsOneWidget);
          if (card == child) {
            expect(
              _in(child, find.byKey(TestIds.key(TestIds.childRequestCreate))),
              findsOneWidget,
            );
          }
          expect(tester.takeException(), isNull);
        }
      },
    );
  }
}
