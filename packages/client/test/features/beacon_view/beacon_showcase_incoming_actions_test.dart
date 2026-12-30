import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_lobby/domain/entity/beacon_lobby.dart';
import 'package:tentura/features/beacon_lobby/domain/use_case/beacon_lobby_case.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../beacon_lobby/fake_lobby_port.dart';
import 'beacon_detail_header_finders.dart';
import 'beacon_view_screen_harness.dart';
import 'questions_chat_support.dart';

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
    afterGetItRegistered: () async {
      await registerQuestionsChat();
      final port = FakeLobbyPort(viewerId: _viewerId)
        ..accessAnswer = const BeaconLobbyAccess(canRead: true, canPost: true);
      GetIt.I.registerSingleton<BeaconLobbyCase>(
        lobbyCaseFor(port, FakeRealtimeSyncPort()),
      );
    },
  );
  addTearDown(() => GetIt.I.unregister<BeaconLobbyCase>());
  await pumpBesideChat(tester);
  expect(find.byType(BeaconShowcaseSurface), findsOneWidget);
}

Finder _secondary(String label) => _inShowcase(
  find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<ButtonStyleButton>(),
  ),
);

/// What a reader sees of one secondary action: its component, paint and size.
({
  Type component,
  Color fill,
  Color? labelColor,
  Color? iconColor,
  Color? hoverOverlay,
  Size size,
})
_secondaryLook(WidgetTester tester, String label) {
  final button = _secondary(label);
  Finder inButton(Type type) =>
      find.descendant(of: button, matching: find.byType(type));
  final material = tester.widget<Material>(inButton(Material).first);
  return (
    component: tester.widget(button).runtimeType,
    fill: material.type == MaterialType.transparency
        ? Colors.transparent
        : material.color ?? Colors.transparent,
    labelColor: tester
        .renderObject<RenderParagraph>(
          find.descendant(
            of: find.descendant(of: button, matching: find.text(label)),
            matching: find.byType(RichText),
          ),
        )
        .text
        .style
        ?.color,
    iconColor: IconTheme.of(tester.element(inButton(Icon))).color,
    hoverOverlay: tester
        .widget<InkWell>(inButton(InkWell))
        .overlayColor
        ?.resolve({WidgetState.hovered}),
    size: tester.getSize(button),
  );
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

    testWidgets(
      'desktop actions scroll with the details, Questions being the chat beside',
      (
        tester,
      ) async {
        await _openRequest(tester, size: _desktop);
        expect(tester.takeException(), isNull);
        expect(find.byType(BeaconLobbyChat), findsOneWidget);
        expect(find.byKey(BeaconLobbyEntryRow.entryKey), findsNothing);
        final text = _inShowcase(find.text('Help carry a ladder on Saturday.'));
        final scroll = find.ancestor(
          of: text,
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
        final sectionGap = tester.element(text).tt.sectionGap;
        expect(
          [for (final button in buttons) tester.getRect(button).bottom],
          everyElement(lessThan(_desktop.height - sectionGap)),
          reason:
              'short content must not pin the actions to the viewport bottom',
        );
        for (final button in buttons) {
          expect(find.descendant(of: scroll, matching: button), findsOneWidget);
          expect(
            tester.getSize(button).width,
            lessThan(tester.getSize(scroll).width / 2),
            reason: 'a wide window sizes a button by its label',
          );
          expect(
            tester.getTopLeft(button).dy,
            greaterThanOrEqualTo(tester.getBottomLeft(text).dy),
          );
        }
      },
    );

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

    for (final brightness in Brightness.values) {
      testWidgets(
        '375px RU ${brightness.name}: Follow and Forward look the same at '
        'rest and under the pointer',
        (tester) async {
          const locale = Locale('ru');
          await _openRequest(
            tester,
            size: const Size(375, 667),
            locale: locale,
            brightness: brightness,
          );
          expect(tester.takeException(), isNull);
          final l10n = lookupL10n(locale);
          final follow = _secondaryLook(tester, l10n.beaconHeaderWatch);
          final forward = _secondaryLook(tester, l10n.labelForward);
          expect(forward, follow);
          expect(follow.fill.a, 0, reason: 'no resting fill');
          expect(follow.size.height, greaterThanOrEqualTo(48));
          expect(
            tester.getCenter(_secondary(l10n.labelForward)).dy,
            tester.getCenter(_secondary(l10n.beaconHeaderWatch)).dy,
            reason: 'the two share a row',
          );
        },
      );
    }
  });
}
