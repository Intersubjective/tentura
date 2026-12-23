import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/domain/entity/help_offer_admission_action.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_lobby/domain/use_case/beacon_lobby_case.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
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

/// Painted chrome stays at the design-system button height; Material adds
/// padded hit testing around it (#1647).
void expectHudButtonGeometry(
  WidgetTester tester,
  Finder hudButton, {
  required double buttonHeight,
}) {
  final material = find.descendant(
    of: hudButton,
    matching: find.byWidgetPredicate(
      (widget) => widget is FilledButton || widget is OutlinedButton,
    ),
  );
  expect(material, findsOneWidget);
  expect(tester.getSize(material).height, closeTo(buttonHeight, 1.01));
  final tap = tester.getSize(hudButton.hitTestable());
  expect(tap.height, greaterThanOrEqualTo(48));
  expect(tap.width, greaterThanOrEqualTo(48));
}

BeaconViewState _outsiderState() {
  final base = beaconViewHarnessAuthorState();
  return base.copyWith(
    beacon: base.beacon.copyWith(accessLevel: BeaconAccessLevel.fromInt(2)),
    myProfile: const Profile(id: 'outsider-1647', displayName: 'Out'),
  );
}

BeaconViewState _helperState() {
  final base = beaconViewHarnessAuthorState();
  return base.copyWith(
    beacon: base.beacon.copyWith(accessLevel: BeaconAccessLevel.fromInt(1)),
    myProfile: _helper,
    isHelpOffered: true,
    helpOffers: [
      TimelineHelpOffer(
        user: _helper,
        message: 'I can help',
        createdAt: kBeaconViewHarnessNow,
        updatedAt: kBeaconViewHarnessNow,
        coordinationResponse: CoordinationResponseType.useful,
        admissionAction: HelpOfferAdmissionAction.accept,
        roomAccess: RoomAccessBits.admitted,
        stakeState: CommitmentStakeState.acknowledged,
      ),
    ],
    roomParticipants: [
      ...base.roomParticipants,
      BeaconParticipant(
        id: 'p-helper',
        beaconId: kBeaconViewHarnessBeaconId,
        userId: _helper.id,
        role: BeaconParticipantRoleBits.helper,
        status: BeaconParticipantStatusBits.committed,
        roomAccess: RoomAccessBits.admitted,
        createdAt: kBeaconViewHarnessNow,
        updatedAt: kBeaconViewHarnessNow,
      ),
    ],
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

  testWidgets('#1647 icon-only HUD button painted height and tap target', (
    tester,
  ) async {
    final tt = TenturaTheme.light().extension<TenturaTokens>()!;
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: BeaconHudIconActionButton(
              icon: Icons.add,
              tooltip: 'Add',
              onPressed: () {},
            ),
          ),
        ),
      ),
    );
    final button = find.byType(BeaconHudIconActionButton);
    expectHudButtonGeometry(tester, button, buttonHeight: tt.buttonHeight);
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets(
      '#1647 RU Now showcase Offer help: painted 40 dp, tap ≥48 at scale $scale',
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
        expectHudButtonGeometry(
          tester,
          offer,
          buttonHeight: tt.buttonHeight,
        );
        expect(find.byType(BeaconShowcaseSurface), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('#1647 EN helper Now HUD backup offer geometry', (tester) async {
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
    expectHudButtonGeometry(tester, offer, buttonHeight: tt.buttonHeight);
  });

  testWidgets('#1647 RU author Overview HUD primary action geometry', (
    tester,
  ) async {
    final tt = TenturaTheme.light().extension<TenturaTokens>()!;
    final state = _authorReviewOffersState();
    final l10n = lookupL10n(const Locale('ru'));
    final spec = deriveBeaconHudAuthorActSpec(l10n: l10n, state: state);
    expect(spec, isNotNull);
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
              onPressed: () {},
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
    expectHudButtonGeometry(
      tester,
      authorAction,
      buttonHeight: tt.buttonHeight,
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
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: BeaconLobbyEntryRow(
              beaconId: kBeaconViewHarnessBeaconId,
              isAuthor: false,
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
