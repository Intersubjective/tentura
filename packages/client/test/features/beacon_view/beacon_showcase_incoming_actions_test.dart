import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_lobby/domain/entity/beacon_lobby.dart';
import 'package:tentura/features/beacon_lobby/domain/use_case/beacon_lobby_case.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../beacon_lobby/fake_lobby_port.dart';
import 'beacon_detail_header_finders.dart';
import 'beacon_view_screen_harness.dart';

const _phone = Size(390, 844);
const _desktop = Size(1440, 900);
const _viewerId = 'UoutgoingVolunteer';
const _en = Locale('en');

Finder _inShowcase(Finder matching) => find.descendant(
  of: find.byType(BeaconShowcaseSurface),
  matching: matching,
);

Finder _offerHelp(L10n l10n) => _inShowcase(
  find.widgetWithText(FilledButton, l10n.labelOfferHelp),
);

Future<void> _openRequest(
  WidgetTester tester, {
  required Size size,
  Brightness brightness = Brightness.light,
  Locale locale = _en,
  TextScaler textScaler = TextScaler.noScaling,
  String description = 'Help carry a ladder on Saturday.',
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetViewInsets);
  addTearDown(tester.view.resetViewPadding);
  addTearDown(tester.view.resetPadding);
  final fixture = beaconViewHarnessAuthorState();
  await pumpBeaconViewHarness(
    tester,
    size: size,
    brightness: brightness,
    locale: locale,
    textScaler: textScaler,
    useViewInsets: true,
    beaconState: fixture.copyWith(
      beacon: fixture.beacon.copyWith(
        accessLevel: BeaconAccessLevel.observer,
        description: description,
        viewerCanForward: true,
      ),
      myProfile: const Profile(id: _viewerId, displayName: 'Alex'),
      membershipRead: BeaconContextSlice.loadedEmpty,
      ownOfferRead: BeaconContextSlice.loadedEmpty,
      roomParticipants: const [],
      inboxStatus: InboxItemStatus.needsMe,
    ),
    threadsState: beaconViewHarnessThreadsState(),
    afterGetItRegistered: () {
      final port = FakeLobbyPort(viewerId: _viewerId)
        ..accessAnswer = const BeaconLobbyAccess(canRead: true, canPost: true);
      GetIt.I.registerSingleton<BeaconLobbyCase>(
        lobbyCaseFor(port, FakeRealtimeSyncPort()),
      );
    },
  );
  addTearDown(() => GetIt.I.unregister<BeaconLobbyCase>());
  await tester.pumpAndSettle();
  expect(find.byType(BeaconShowcaseSurface), findsOneWidget);
}

void _expectOutsiderActions(L10n l10n) {
  expect(_offerHelp(l10n), findsOneWidget);
  expect(_inShowcase(find.bySubtype<FilledButton>()), findsOneWidget);
  _expectOutsiderSecondaryActions(l10n);
}

void _expectOutsiderSecondaryActions(L10n l10n) {
  for (final label in [l10n.beaconHeaderWatch, l10n.labelForward]) {
    expect(_inShowcase(find.widgetWithText(TextButton, label)), findsOneWidget);
  }
  expect(_inShowcase(find.bySubtype<OutlinedButton>()), findsNothing);
}

void main() {
  group('Incoming Request', () {
    tearDown(unregisterBeaconViewHarnessGetIt);
    final l10n = lookupL10n(_en);

    for (final size in [_phone, _desktop]) {
      for (final brightness in Brightness.values) {
        testWidgets(
          '${size.width.toInt()}px ${brightness.name}: Offer help is the '
          'only filled action; Follow and Forward are text actions',
          (tester) async {
            await _openRequest(tester, size: size, brightness: brightness);
            expect(tester.takeException(), isNull);
            expect(_inShowcase(requestDetailHeader), findsOneWidget);
            expect(find.byType(BeaconSurfaceTabs), findsNothing);
            _expectOutsiderActions(l10n);
          },
        );
      }
    }

    testWidgets('desktop actions scroll directly below the Questions card', (
      tester,
    ) async {
      await _openRequest(tester, size: _desktop);
      expect(tester.takeException(), isNull);
      final lastCard = find.byKey(BeaconLobbyEntryRow.entryKey);
      expect(lastCard, findsOneWidget);
      final scroll = find.ancestor(
        of: lastCard,
        matching: find.byType(Scrollable),
      );
      expect(scroll, findsOneWidget);

      final labels = [
        l10n.labelOfferHelp,
        l10n.beaconHeaderWatch,
        l10n.labelForward,
      ];
      final buttons = [
        for (final label in labels)
          _inShowcase(
            find.ancestor(
              of: find.text(label),
              matching: find.bySubtype<ButtonStyleButton>(),
            ),
          ),
      ];
      final sectionGap = tester.element(lastCard).tt.sectionGap;
      expect(
        [for (final button in buttons) tester.getRect(button).bottom],
        everyElement(lessThan(_desktop.height - sectionGap)),
        reason: 'short content must not pin the actions to the viewport bottom',
      );
      for (final button in buttons) {
        expect(find.descendant(of: scroll, matching: button), findsOneWidget);
        expect(
          tester.getTopLeft(button).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(lastCard).dy),
        );
      }
    });

    testWidgets('phone Offer help stays put while content scrolls and clears '
        'the keyboard and home indicator', (tester) async {
      await _openRequest(
        tester,
        size: _phone,
        description: List.filled(45, 'Bring a ladder on Saturday.').join('\n'),
      );
      final offer = _offerHelp(l10n);
      await tester.tap(find.text(l10n.beaconShowcaseReadMore));
      await tester.pumpAndSettle();
      final scroll = _inShowcase(find.byType(Scrollable));
      expect(scroll, findsOneWidget);
      expect(find.descendant(of: scroll, matching: offer), findsNothing);
      final start = tester.getRect(offer);
      await tester.drag(scroll, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(scroll).position.pixels,
        greaterThan(0),
      );
      expect(tester.getRect(offer), start);

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(offer).dy, lessThanOrEqualTo(544));
      tester.view
        ..resetViewInsets()
        ..viewPadding = const FakeViewPadding(bottom: 34)
        ..padding = const FakeViewPadding(bottom: 34);
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(offer).dy, lessThanOrEqualTo(810));
      expect(tester.takeException(), isNull);
      _expectOutsiderActions(l10n);
    });

    testWidgets(
      'large Russian text fits the outsider actions on a small phone',
      (
        tester,
      ) async {
        const locale = Locale('ru');
        await _openRequest(
          tester,
          size: const Size(375, 667),
          locale: locale,
          textScaler: const TextScaler.linear(1.3),
        );
        expect(tester.takeException(), isNull);
        final l10n = lookupL10n(locale);
        expect(_offerHelp(l10n), findsOneWidget);
        expect(_inShowcase(find.bySubtype<FilledButton>()), findsOneWidget);
        _expectOutsiderSecondaryActions(l10n);
      },
    );
  });
}
