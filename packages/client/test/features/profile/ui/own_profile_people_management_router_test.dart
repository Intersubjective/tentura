@Tags(['repo-files'])
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/friends/ui/widget/people_without_accounts.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_statements_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../support/no_profile_statements.dart';
import '../../../support/profile_screen_harness.dart';
import '../../home/home_cold_deep_link_tab_traversal_test.dart'
    show startProfileAndNetworkHome;
import '../profile_people_test_fixture.dart';

const _people = 'My People';
const _invites = 'Invitations';
final _friends = find.byType(FriendsScreen);
final _profile = find.byType(ProfileScreen);

Future<RootRouter> _startOnProfile(WidgetTester tester) async {
  GetIt.I.registerSingleton<ProfileStatementsCase>(noProfileStatements());
  final router = await startProfileAndNetworkHome(tester);
  expect(tester.takeException(), isNull);
  expect(router.activeHomeTabIndex, HomeTabSpec.forTab(HomeTab.me).index);
  expect(_profile, findsOneWidget);
  expect(find.text(wireProfileName), findsOneWidget);
  return router;
}

Future<void> _selectProfile(WidgetTester tester, RootRouter router) async {
  router
      .innerRouterOf<TabsRouter>(HomeRoute.name)!
      .setActiveIndex(
        HomeTabSpec.forTab(HomeTab.me).index,
      );
  await tester.pumpAndSettle();
  expect(_profile, findsOneWidget);
}

Future<void> _tapDestination(WidgetTester tester, String label) async {
  final tile = inside(_profile, find.widgetWithText(TenturaMenuTile, label));
  // The actual ProfileRoute includes the publications section, so the
  // supporting menu can be below the scroll viewport and its cache.
  await tester.scrollUntilVisible(
    tile,
    120,
    scrollable: inside(_profile, find.byType(Scrollable)),
  );
  await tapProfileControl(tester, tile);
}

void _expectDestination(
  WidgetTester tester,
  RootRouter router, {
  required int tab,
}) {
  expect(tester.takeException(), isNull);
  expect(router.activeHomeTabIndex, HomeTabSpec.forTab(HomeTab.network).index);
  expect(_profile, findsNothing);
  expect(_friends, findsOneWidget);
  expect(find.byType(FriendsScreen, skipOffstage: false), findsOneWidget);
  final tabBar = inside(_friends, find.byType(TabBar));
  expect(tabBar, findsOneWidget);
  expect(tester.widget<TabBar>(tabBar).controller!.index, tab);
  final l10n = L10n.of(tester.element(_friends))!;
  if (tab == 1) {
    for (final segment in [
      l10n.friendsInvitesSegmentPending,
      l10n.friendsInvitesSegmentAccepted,
    ]) {
      expect(
        inside(_friends, find.text(segment)).hitTestable(),
        findsOneWidget,
      );
    }
  } else {
    expect(
      inside(_friends, find.text(l10n.friendsTitle)).hitTestable(),
      findsOneWidget,
    );
    expect(
      inside(
        _friends,
        find.text(l10n.friendsInvitesSegmentAccepted),
      ).hitTestable(),
      findsNothing,
    );
  }
}

void main() {
  setUpAll(initializeDateFormatting);
  for (final (first, second) in [(_people, _invites), (_invites, _people)]) {
    testWidgets(
      'Profile management opens $first on a fresh Network branch and $second on return',
      (tester) async {
        await withWireOwnProfile(tester, (_, _) async {
          final router = await _startOnProfile(tester);
          for (final label in [first, second, first]) {
            await _tapDestination(tester, label);
            _expectDestination(tester, router, tab: label == _people ? 0 : 1);
            await _selectProfile(tester, router);
          }
        });
      },
    );
  }

  for (final copyInvite in [false, true]) {
    final destination = copyInvite ? _invites : _people;
    testWidgets(
      'Profile management shows ${copyInvite ? 'the copied link under Pending' : 'the newly saved contact under Not on Tentura yet'} without refresh',
      (tester) async {
        final clipboard = <String>[];
        final messenger = tester.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboard.add((call.arguments as Map)['text'] as String);
            }
            return null;
          });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        await withWireOwnProfile(tester, (_, sent) async {
          final router = await _startOnProfile(tester);
          final l10n = lookupL10n(const Locale('en'));
          // Load both management surfaces before mutation, so stale cached lists
          // cannot pass merely by loading for the first time after the write.
          unawaited(router.openInvitations());
          await waitForProfilePeople(
            tester,
            inside(_friends, find.text('Clara')),
          );
          expect(inside(_friends, find.text(newPersonName)), findsNothing);
          final tabs = inside(_friends, find.byType(TabBar));
          await tapProfileControl(
            tester,
            inside(tabs, find.text(l10n.friendsTitle)),
          );
          _expectDestination(tester, router, tab: 0);
          expect(inside(_friends, find.text(newPersonName)), findsNothing);
          await _selectProfile(tester, router);

          await openProfileAddPerson(tester, l10n);
          await saveProfilePerson(tester, l10n);
          expectNoInviteWrite(sent);
          if (copyInvite) {
            await tapProfileControl(tester, find.text(l10n.personCopyLink));
            final done = find.text(l10n.personCreateDone);
            await waitForProfilePeople(tester, done);
            final ensure = sent.where(
              (request) => request.operationName == 'PhantomInviteEnsure',
            );
            expect(ensure, hasLength(1));
            expect(clipboard, hasLength(1));
            expect(clipboard.single, contains('Ianna00000001'));
            await tapProfileControl(tester, done);
          } else {
            await tapProfileControl(tester, find.text(l10n.personCreateNotNow));
            expectNoInviteWrite(sent);
          }
          expect(_profile, findsOneWidget);
          await _tapDestination(tester, destination);
          _expectDestination(tester, router, tab: copyInvite ? 1 : 0);
          final name = inside(_friends, find.text(newPersonName));
          await waitForProfilePeople(tester, name);
          expect(inside(_friends, find.text(newPersonName)), findsOneWidget);
          if (copyInvite) {
            final pending = inside(
              _friends,
              find.widgetWithText(
                FilterChip,
                l10n.friendsInvitesSegmentPending,
              ),
            );
            expect(pending.hitTestable(), findsOneWidget);
            expect(tester.widget<FilterChip>(pending).selected, isTrue);
            final accepted = inside(
              _friends,
              find.text(l10n.friendsInvitesSegmentAccepted),
            );
            await tapProfileControl(tester, accepted);
            await waitForProfilePeople(
              tester,
              inside(
                _friends,
                find.text(l10n.friendsInvitesAcceptedEmptyTitle),
              ),
            );
            expect(
              name,
              findsNothing,
              reason: 'A copied link is Pending, not Accepted',
            );
          } else {
            final section = inside(
              _friends,
              find.byType(PeopleWithoutAccounts),
            );
            expect(
              inside(section, find.text(l10n.peopleWithoutAccounts)),
              findsOneWidget,
            );
            expect(inside(section, find.text(newPersonName)), findsOneWidget);
          }
        });
      },
    );
  }
}
