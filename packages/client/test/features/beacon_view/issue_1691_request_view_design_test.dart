// Design review #1691 (7.91.1): Request view spacing, hierarchy and chrome.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_lobby/domain/use_case/beacon_lobby_case.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_pinned_block.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_title.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';

import '../beacon_lobby/fake_lobby_port.dart';
import '../../support/phone_surface.dart';
import 'beacon_detail_header_finders.dart';
import 'beacon_view_screen_harness.dart';
import 'pinned_facts_carousel_fixtures.dart';
import 'questions_chat_support.dart';

const _phone375 = Size(375, 667);
const _ru = Locale('ru');
const _viewer = 'vera';

Future<void> _openCompactShowcase(
  WidgetTester tester, {
  TextScaler textScaler = const TextScaler.linear(1.3),
}) async {
  tester.view
    ..physicalSize = _phone375
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  if (GetIt.I.isRegistered<BeaconLobbyCase>()) {
    await GetIt.I.unregister<BeaconLobbyCase>();
  }
  GetIt.I.registerSingleton<BeaconLobbyCase>(
    lobbyCaseFor(
      FakeLobbyPort(viewerId: _viewer, authorId: kBeaconViewHarnessAuthorId),
      FakeRealtimeSyncPort(),
    ),
  );
  addTearDown(() => GetIt.I.unregister<BeaconLobbyCase>());
  const me = Profile(id: _viewer, displayName: 'QA Vera');
  final author = beaconViewHarnessAuthorState();
  await pumpBeaconViewHarness(
    tester,
    size: _phone375,
    locale: _ru,
    textScaler: textScaler,
    beaconState: author.copyWith(
      beacon: author.beacon.copyWith(
        description: 'Help on Saturday.',
        accessLevel: BeaconAccessLevel.observer,
        viewerCanForward: true,
      ),
      myProfile: me,
      roomParticipants: const [],
      membershipRead: BeaconContextSlice.loadedEmpty,
      ownOfferRead: BeaconContextSlice.loadedEmpty,
    ),
    threadsState: beaconViewHarnessThreadsState(),
    afterGetItRegistered: registerQuestionsChat,
  );
  await pumpBesideChat(tester);
  expect(find.byType(BeaconShowcaseSurface), findsOneWidget);
}

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets(
    'issue 1691: compact showcase keeps lifecycle pill in the top bar (RU 375×1.3)',
    (tester) async {
      await _openCompactShowcase(tester);
      final bar = find.byType(TenturaTopBar);
      expect(
        find.descendant(of: bar, matching: find.byType(TenturaStatusPill)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: requestDetailHeader,
          matching: find.byType(TenturaStatusPill),
        ),
        findsNothing,
      );
      expect(find.byType(BeaconViewToolbarTitle), findsOneWidget);
    },
  );

  testWidgets(
    'issue 1691: pinned facts leave cardGap below Reach (RU 375)',
    (tester) async {
      await pumpFactOverview(
        tester,
        [carouselFact(0), carouselFact(1)],
        size: _phone375,
        locale: _ru,
      );
      final tt = tester.element(find.byType(BeaconHudPinnedBlock)).tt;
      final reachRow = find.ancestor(
        of: find.byIcon(Icons.send_outlined),
        matching: find.byType(TenturaListRow),
      );
      final fact = carouselCards.first;
      expect(reachRow, findsOneWidget);
      expect(fact, findsOneWidget);
      final gap =
          tester.getTopLeft(fact).dy - tester.getBottomLeft(reachRow).dy;
      expect(gap, greaterThanOrEqualTo(tt.cardGap - 0.5));
    },
  );
}
