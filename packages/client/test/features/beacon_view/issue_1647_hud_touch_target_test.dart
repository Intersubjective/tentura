import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_lobby/domain/use_case/beacon_lobby_case.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_message_dialog.dart';
import 'package:tentura/features/beacon_view/ui/presenter/beacon_hud_author_action.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_action_button.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_pinned_block.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../beacon_lobby/fake_lobby_port.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/phone_surface.dart';
import '../../support/root_title_expectations.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_author_act_block.dart';

import 'beacon_view_screen_harness.dart';

const _helper = Profile(id: 'helper-1647', displayName: 'Helper');

/// The painted button: the Material surface, not the padded tap target that
/// surrounds it.
Finder _painted(Finder hudButton) =>
    find.descendant(of: hudButton, matching: find.byType(Material)).first;

/// #1647: painted height stays at the design-system button height, the painted
/// chrome is not narrower than its slot, and a tap 3 dp above it still lands.
Future<void> expectHudButtonTapsAboveChrome(
  WidgetTester tester,
  Finder hudButton, {
  required double buttonHeight,
  required bool Function() registered,
}) async {
  final painted = tester.getRect(_painted(hudButton));
  final slot = tester.getRect(hudButton);
  expect(painted.height, closeTo(buttonHeight, 0.01));
  expect(registered(), isFalse);
  await tester.tapAt(painted.topCenter - const Offset(0, 3));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  expect(registered(), isTrue, reason: 'tap 3 dp above $painted was lost');
  expect(painted.width, closeTo(slot.width, 0.01));
  expect(painted.width, greaterThanOrEqualTo(48));
}

bool _offerDialogOpen() =>
    find.byType(HelpOfferMessageDialog).evaluate().isNotEmpty;

BeaconViewState _outsiderState() {
  final base = beaconViewHarnessAuthorState();
  return base.copyWith(
    beacon: base.beacon.copyWith(accessLevel: BeaconAccessLevel.fromInt(2)),
    myProfile: const Profile(id: 'outsider-1647', displayName: 'Out'),
  );
}

BeaconViewState _authorReviewOffersState() {
  final base = beaconViewHarnessAuthorState();
  return base.copyWith(
    helpOffers: [
      TimelineHelpOffer(
        user: const Profile(id: 'pending-1647', displayName: 'Pending'),
        message: 'offer',
        createdAt: kBeaconViewHarnessNow,
        updatedAt: kBeaconViewHarnessNow,
      ),
    ],
    offersRead: BeaconContextSlice.loaded,
  );
}

Future<void> _pumpHarness(
  WidgetTester tester, {
  required BeaconViewState beaconState,
  Locale locale = const Locale('en'),
  double textScale = 1,
}) async {
  useTitleTestViewport(tester, kPhoneSurface, textScale);
  await pumpBeaconViewHarness(
    tester,
    size: kPhoneSurface,
    beaconState: beaconState,
    threadsState: beaconViewHarnessThreadsState(),
    viewTab: 'now',
    locale: locale,
    textScaler: TextScaler.linear(textScale),
  );
  await tester.pump(const Duration(seconds: 3));
  await tester.pump(const Duration(milliseconds: 100));
}

Finder _offerHelp(L10n l10n) => find.ancestor(
  of: find.text(l10n.labelOfferHelp),
  matching: find.byType(BeaconHudActionButton),
);

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets('#1647 icon-only HUD button: tap above the painted chrome', (
    tester,
  ) async {
    final tt = TenturaTheme.light().extension<TenturaTokens>()!;
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: Center(
              child: BeaconHudIconActionButton(
                icon: Icons.add,
                tooltip: 'Add',
                onPressed: () => taps++,
              ),
            ),
          ),
        ),
      ),
    );
    await expectHudButtonTapsAboveChrome(
      tester,
      find.byType(BeaconHudIconActionButton),
      buttonHeight: tt.buttonHeight,
      registered: () => taps == 1,
    );
  });

  testWidgets('#1647 HUD button keeps its Wrap neighbour on the same line', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: Wrap(
              children: [
                BeaconHudActionButton(
                  icon: Icons.add,
                  label: 'Offer',
                  onPressed: () {},
                ),
                TextButton(onPressed: () {}, child: const Text('Leave')),
              ],
            ),
          ),
        ),
      ),
    );
    expect(
      tester.getCenter(find.byType(TextButton)).dy,
      closeTo(tester.getCenter(find.byType(BeaconHudActionButton)).dy, 0.01),
    );
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets(
      '#1647 RU Now showcase Offer help: full width, taps above, $scale',
      (tester) async {
        final tt = TenturaTheme.light().extension<TenturaTokens>()!;
        await _pumpHarness(
          tester,
          beaconState: _outsiderState(),
          locale: const Locale('ru'),
          textScale: scale,
        );
        final l10n = lookupL10n(const Locale('ru'));
        final offer = _offerHelp(l10n);
        expect(offer, findsOneWidget);
        expect(find.byType(BeaconShowcaseSurface), findsOneWidget);
        await expectHudButtonTapsAboveChrome(
          tester,
          offer,
          buttonHeight: tt.buttonHeight,
          registered: _offerDialogOpen,
        );
        // The showcase column stretches its actions across the surface.
        final column = find
            .ancestor(of: offer, matching: find.byType(Column))
            .first;
        expect(
          tester.getSize(_painted(offer)).width,
          closeTo(tester.getSize(column).width, 0.01),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('#1647 EN helper Now HUD backup offer: full slot, taps above', (
    tester,
  ) async {
    final tt = TenturaTheme.light().extension<TenturaTokens>()!;
    final state = beaconViewHarnessAuthorState().copyWith(
      beacon: beaconViewHarnessAuthorState().beacon.copyWith(
        status: BeaconStatus.enoughHelp,
        accessLevel: BeaconAccessLevel.fromInt(1),
      ),
      myProfile: _helper,
      isHelpOffered: false,
      helpOffers: const [],
      offersRead: BeaconContextSlice.loaded,
    );
    await _pumpHarness(tester, beaconState: state);
    final l10n = lookupL10n(const Locale('en'));
    final offer = find.ancestor(
      of: find.text(l10n.beaconOfferHelpAsBackup),
      matching: find.byType(BeaconHudActionButton),
    );
    expect(find.byType(BeaconHudPinnedBlock), findsOneWidget);
    expect(
      find.ancestor(of: offer, matching: find.byType(Expanded)),
      findsWidgets,
    );
    await expectHudButtonTapsAboveChrome(
      tester,
      offer,
      buttonHeight: tt.buttonHeight,
      registered: _offerDialogOpen,
    );
  });

  testWidgets('#1647 RU author HUD primary action: full width, taps above', (
    tester,
  ) async {
    final tt = TenturaTheme.light().extension<TenturaTokens>()!;
    final state = _authorReviewOffersState();
    final l10n = lookupL10n(const Locale('ru'));
    final spec = deriveBeaconHudAuthorActSpec(l10n: l10n, state: state);
    expect(spec, isNotNull);
    var taps = 0;
    await usePhoneSurface(tester);
    // The window class reads the view: a phone fills the width.
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = kPhoneSurface;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: BeaconHudAuthorActBlock(
              spec: spec!,
              onPressed: () => taps++,
            ),
          ),
        ),
      ),
    );
    final authorAction = find.ancestor(
      of: find.text(spec.label),
      matching: find.byType(BeaconHudActionButton),
    );
    expect(authorAction, findsOneWidget);
    await expectHudButtonTapsAboveChrome(
      tester,
      authorAction,
      buttonHeight: tt.buttonHeight,
      registered: () => taps == 1,
    );
    expect(
      tester.getSize(_painted(authorAction)).width,
      closeTo(
        tester.getSize(find.byType(BeaconHudAuthorActBlock)).width,
        0.01,
      ),
    );
  });

  testWidgets('#1647 Questions row tap target at 375×667 (measurement)', (
    tester,
  ) async {
    registerFakeAppNavigator();
    await usePhoneSurface(tester);
    final port = FakeLobbyPort(
      viewerId: 'recipient',
      authorId: kBeaconViewHarnessAuthorId,
      offerers: {'recipient'},
    );
    GetIt.I.registerSingleton(
      lobbyCaseFor(port, FakeRealtimeSyncPort()),
    );
    addTearDown(() => GetIt.I.unregister<BeaconLobbyCase>());
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: const TenturaResponsiveScope(
          child: Scaffold(
            body: BeaconLobbyEntryRow(
              beaconId: kBeaconViewHarnessBeaconId,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final entry = find.byKey(BeaconLobbyEntryRow.entryKey);
    expect(entry, findsOneWidget);
    final painted = tester.getSize(entry);
    final tap = tester.getSize(entry.hitTestable());
    expect(painted.height, greaterThanOrEqualTo(48));
    expect(tap.height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  });
}
