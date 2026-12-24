import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_capabilities.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_child_requests_section.dart';
import 'package:tentura/features/beacon_lobby/domain/use_case/beacon_lobby_case.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../beacon_lobby/fake_lobby_port.dart';
import 'beacon_view_screen_harness.dart';

Future<void> _pumpRequest(
  WidgetTester tester, {
  required Size size,
  Locale locale = const Locale('en'),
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
    locale: locale,
    viewTab: 'now',
    hierarchyCubit: hierarchy,
    beaconState: author.copyWith(
      beacon: author.beacon.copyWith(accessLevel: BeaconAccessLevel.author),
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

double _leadingEdge(WidgetTester tester, Finder target) {
  return tester.getRect(target).left;
}

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  for (final size in [const Size(1440, 900), const Size(375, 667)]) {
    testWidgets(
      'Questions card lines up with sibling cards at ${size.width.toInt()}×${size.height.toInt()}',
      (tester) async {
        await _pumpRequest(tester, size: size);
        final l10n = lookupL10n(const Locale('en'));
        final scrollable = find
            .descendant(
              of: find.byType(BeaconNowSurface),
              matching: find.byType(Scrollable),
            )
            .first;
        final childSection = find.byType(BeaconChildRequestsSection);
        final questions = find.byKey(BeaconLobbyEntryRow.entryKey);
        await tester.scrollUntilVisible(
          questions,
          120,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: questions,
            matching: find.text(l10n.beaconLobbyTitle),
          ),
          findsOneWidget,
        );
        await tester.scrollUntilVisible(
          childSection,
          120,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(childSection, findsOneWidget);
        expect(
          _leadingEdge(tester, questions),
          closeTo(_leadingEdge(tester, childSection), 0.5),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('Questions card gutter matches siblings in Russian at 375×667', (
    tester,
  ) async {
    await _pumpRequest(
      tester,
      size: const Size(375, 667),
      locale: const Locale('ru'),
    );
    final l10n = lookupL10n(const Locale('ru'));
    final scrollable = find
        .descendant(
          of: find.byType(BeaconNowSurface),
          matching: find.byType(Scrollable),
        )
        .first;
    final childSection = find.byType(BeaconChildRequestsSection);
    final questions = find.byKey(BeaconLobbyEntryRow.entryKey);
    await tester.scrollUntilVisible(questions, 120, scrollable: scrollable);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: questions,
        matching: find.text(l10n.beaconLobbyTitle),
      ),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      childSection,
      120,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    expect(
      _leadingEdge(tester, questions),
      closeTo(_leadingEdge(tester, childSection), 0.5),
    );
    expect(tester.takeException(), isNull);
  });
}
