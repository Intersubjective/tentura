// #1691: on the Request screen the desktop action card is inset like the
// description card above it (16 px, not twice that), the phone action panel
// keeps its one 16 px inset, and the Reach row shows the whole forward count
// at large text.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_lobby/domain/entity/beacon_lobby.dart';
import 'package:tentura/features/beacon_lobby/domain/use_case/beacon_lobby_case.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/typography_expectations.dart';
import '../beacon_lobby/fake_lobby_port.dart';
import 'beacon_view_screen_harness.dart';
import 'questions_chat_support.dart';
import 'reach_count_expectations.dart';

const _phone = Size(375, 667);
const _desktop = Size(1440, 900);
const _viewer = Profile(id: 'UoutgoingVolunteer', displayName: 'Alex');
const _description = 'Help carry a ladder on Saturday.';
const _cardInset = 16.0;
const _pendingKey = Key('beaconShowcaseOfferPending');

Finder _inShowcase(Finder matching) => find.descendant(
  of: find.byType(BeaconShowcaseSurface),
  matching: matching,
);

Finder _button(String label) => _inShowcase(
  find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<ButtonStyleButton>(),
  ),
);

/// The nearest design-system card around [content].
Rect _cardAround(WidgetTester tester, Finder content) => tester.getRect(
  find
      .ancestor(
        of: content,
        matching: find.byWidgetPredicate(
          (w) => w is TenturaTechCard || w is TenturaTechCardStatic,
        ),
      )
      .first,
);

double _iconLeft(WidgetTester tester, String label) => tester
    .getRect(
      find.descendant(of: _button(label), matching: find.byType(Icon)),
    )
    .left;

Future<void> _openAsOutsider(
  WidgetTester tester, {
  required Size size,
  required Locale locale,
  bool offerPending = false,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final author = beaconViewHarnessAuthorState();
  var state = author.copyWith(
    beacon: author.beacon.copyWith(
      accessLevel: BeaconAccessLevel.observer,
      description: _description,
      viewerCanForward: true,
    ),
    myProfile: _viewer,
    membershipRead: BeaconContextSlice.loadedEmpty,
    ownOfferRead: BeaconContextSlice.loadedEmpty,
    roomParticipants: const [],
    inboxStatus: InboxItemStatus.needsMe,
  );
  if (offerPending) {
    state = state.copyWith(
      helpOffers: [
        TimelineHelpOffer(
          user: _viewer,
          message: 'I have a van!',
          createdAt: kBeaconViewHarnessNow,
          updatedAt: kBeaconViewHarnessNow,
        ),
      ],
      isHelpOffered: true,
      inboxStatus: null,
    );
  }
  await pumpBeaconViewHarness(
    tester,
    size: size,
    locale: locale,
    beaconState: state,
    threadsState: beaconViewHarnessThreadsState(),
    afterGetItRegistered: () async {
      await registerQuestionsChat();
      GetIt.I.registerSingleton<BeaconLobbyCase>(
        lobbyCaseFor(
          FakeLobbyPort(
              viewerId: _viewer.id,
              authorId: kBeaconViewHarnessAuthorId,
              offerers: {if (offerPending) _viewer.id},
            )
            ..accessAnswer = const BeaconLobbyAccess(
              canRead: true,
              canPost: true,
            ),
          FakeRealtimeSyncPort(),
        ),
      );
    },
  );
  await pumpBesideChat(tester);
  expect(find.byType(BeaconShowcaseSurface), findsOneWidget);
  expect(tester.takeException(), isNull);
}

void main() {
  tearDown(() async {
    await unregisterBeaconViewHarnessGetIt();
    if (GetIt.I.isRegistered<BeaconLobbyCase>()) {
      await GetIt.I.unregister<BeaconLobbyCase>();
    }
  });

  group('wide window: the action card is inset like the description card', () {
    const en = Locale('en');
    final l10n = lookupL10n(en);

    testWidgets('before an offer: Offer help and Follow start at 16 px', (
      tester,
    ) async {
      await _openAsOutsider(tester, size: _desktop, locale: en);
      final text = _inShowcase(find.text(_description));
      expect(text, findsOneWidget);
      final about = _cardAround(tester, text);
      final actions = _cardAround(tester, _button(l10n.labelOfferHelp));
      expect(actions.top, greaterThanOrEqualTo(about.bottom));
      expect(actions.left, moreOrLessEquals(about.left, epsilon: 0.5));
      expect(actions.right, moreOrLessEquals(about.right, epsilon: 0.5));
      expect(_button(l10n.labelForward), findsOneWidget);

      expect(
        {
          'description': tester.getRect(text).left - about.left,
          'Offer help':
              tester.getRect(_button(l10n.labelOfferHelp)).left - actions.left,
          'Follow': _iconLeft(tester, l10n.beaconHeaderWatch) - actions.left,
        },
        {
          'description': moreOrLessEquals(_cardInset, epsilon: 0.5),
          'Offer help': moreOrLessEquals(_cardInset, epsilon: 0.5),
          'Follow': moreOrLessEquals(_cardInset, epsilon: 0.5),
        },
      );
    });

    testWidgets('offer pending: status, Edit and Forward start at 16 px', (
      tester,
    ) async {
      await _openAsOutsider(
        tester,
        size: _desktop,
        locale: en,
        offerPending: true,
      );
      final text = _inShowcase(find.text(_description));
      expect(text, findsOneWidget);
      final about = _cardAround(tester, text);
      final status = _inShowcase(find.byKey(_pendingKey));
      expect(
        find.text('Offer sent to Author'),
        findsOneWidget,
      );
      final actions = _cardAround(tester, status);
      expect(actions.top, greaterThanOrEqualTo(about.bottom));
      expect(actions.left, moreOrLessEquals(about.left, epsilon: 0.5));
      expect(actions.right, moreOrLessEquals(about.right, epsilon: 0.5));

      expect(
        {
          'description': tester.getRect(text).left - about.left,
          'status': tester.getRect(status).left - actions.left,
          'Edit help offer':
              tester.getRect(_button(l10n.beaconCtaEditHelpOffer)).left -
              actions.left,
          'Forward': _iconLeft(tester, l10n.labelForward) - actions.left,
        },
        {
          'description': moreOrLessEquals(_cardInset, epsilon: 0.5),
          'status': moreOrLessEquals(_cardInset, epsilon: 0.5),
          'Edit help offer': moreOrLessEquals(_cardInset, epsilon: 0.5),
          'Forward': moreOrLessEquals(_cardInset, epsilon: 0.5),
        },
      );
    });
  });

  group('375x667 RU: the bottom action panel keeps one 16 px side inset', () {
    const ru = Locale('ru');
    final l10n = lookupL10n(ru);

    testWidgets('before an offer: Offer help spans 16 to 359', (tester) async {
      await _openAsOutsider(tester, size: _phone, locale: ru);
      final rect = tester.getRect(_button(l10n.labelOfferHelp));
      expect(rect.left, moreOrLessEquals(16, epsilon: 0.5));
      expect(rect.right, moreOrLessEquals(359, epsilon: 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('offer pending: the status line starts at 16', (tester) async {
      await _openAsOutsider(
        tester,
        size: _phone,
        locale: ru,
        offerPending: true,
      );
      expect(
        tester.getRect(_inShowcase(find.byKey(_pendingKey))).left,
        moreOrLessEquals(16, epsilon: 0.5),
      );
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets(
    '375x667 RU at 1.3x text: the author Reach row shows the whole forward '
    'count beside Forward',
    (tester) async {
      const ru = Locale('ru');
      await tester.runAsync(loadBundledBodyFont);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = _phone;
      addTearDown(tester.view.reset);
      final author = beaconViewHarnessAuthorState();
      await pumpBeaconViewHarness(
        tester,
        size: _phone,
        locale: ru,
        textScaler: const TextScaler.linear(1.3),
        beaconState: author.copyWith(
          beacon: author.beacon.copyWith(
            description: _description,
            viewerCanForward: true,
          ),
          forwardsLoad: ForwardsLoad.loaded,
          viewerForwardEdges: [
            for (final name in ['Боб', 'Анна', 'Вера'])
              ForwardEdge(
                id: 'F-$name',
                beaconId: author.beacon.id,
                createdAt: kBeaconViewHarnessNow,
                sender: author.myProfile,
                recipient: Profile(id: 'U-$name', displayName: name),
              ),
          ],
        ),
        threadsState: beaconViewHarnessThreadsState(),
        afterGetItRegistered: registerQuestionsChat,
      );
      await pumpBesideChat(tester);
      expect(tester.takeException(), isNull);
      expectReachCountUncutBesideForward(
        tester,
        countText: 'Отправлено 3 людям',
        forwardLabel: 'Переслать',
      );
    },
  );
}
