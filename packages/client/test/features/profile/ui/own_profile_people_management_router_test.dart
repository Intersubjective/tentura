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
import '../../home/ui/rail_expectations.dart';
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
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(_profile, findsOneWidget);
  expect(inside(_profile, find.text(wireProfileName)), findsOneWidget);
  expect(router.activeHomeTabIndex, 4);
  expect(_meStack(router), [ProfileRoute.name]);
}

List<String> _meStack(RootRouter router) => router
    .innerRouterOf<TabsRouter>(HomeRoute.name)!
    .stackRouterOfIndex(4)!
    .stackData
    .map((r) => r.name)
    .toList();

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
  expect(router.activeHomeTabIndex, 4);
  expect(
    router.innerRouterOf<TabsRouter>(HomeRoute.name)!.current.name,
    meTabShell.name,
  );
  expect(_meStack(router), [ProfileRoute.name, FriendsRoute.name]);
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
      // The populated list also has a Trusted section heading.
      inside(tabBar, find.text(l10n.friendsTitle)).hitTestable(),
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
  testWidgets(
    'Profile navigation: server profile opens fetched People and pending Invitations with Back',
    (tester) async {
      await withWireOwnProfile(tester, (_, sent) async {
        final router = await _startOnProfile(tester);
        final start = router.activeHomeTabIndex;
        await _tapDestination(tester, _people);
        await waitForProfilePeople(
          tester,
          inside(_friends, find.text('Alice 0')),
        );
        expect(sent.map((r) => r.operationName), contains('FriendsFetch'));
        expect(start, 4);
        _expectDestination(tester, router, tab: 0);
        await _selectProfile(tester, router);
        await _tapDestination(tester, _invites);
        await waitForProfilePeople(
          tester,
          inside(_friends, find.text('Clara')),
        );
        expect(
          sent.map((r) => r.operationName),
          contains('InvitationsFetchByUserId'),
        );
        _expectDestination(tester, router, tab: 1);
        final pending = find.widgetWithText(
          FilterChip,
          lookupL10n(const Locale('en')).friendsInvitesSegmentPending,
        );
        expect(tester.widget<FilterChip>(pending).selected, isTrue);
        await _selectProfile(tester, router);
      }, wireFriends: 1);
    },
  );

  for (final destination in [_people, _invites]) {
    testWidgets(
      'Profile navigation: $destination retains its position and selection after Requests',
      (tester) async {
        await withWireOwnProfile(
          tester,
          (_, _) async {
            final router = await _startOnProfile(tester);
            await _tapDestination(tester, destination);
            final accepted = find.widgetWithText(
              FilterChip,
              lookupL10n(const Locale('en')).friendsInvitesSegmentAccepted,
            );
            if (destination == _invites) {
              await waitForProfilePeople(
                tester,
                inside(_friends, find.text('Clara')),
              );
              await tapProfileControl(tester, accepted);
              expect(tester.widget<FilterChip>(accepted).selected, isTrue);
            } else {
              await waitForProfilePeople(
                tester,
                inside(_friends, find.text('Alice 0')),
              );
              await tester.drag(find.text('Alice 0'), const Offset(0, -450));
              await tester.pumpAndSettle();
            }
            double offset() => tester
                .stateList<ScrollableState>(
                  inside(_friends, find.byType(Scrollable)),
                )
                .where((s) => s.position.axis == Axis.vertical)
                .fold(
                  0,
                  (max, s) => s.position.pixels > max ? s.position.pixels : max,
                );
            final before = offset();
            if (destination == _people) expect(before, greaterThan(0));
            final tab = destination == _people ? 0 : 1;
            _expectDestination(tester, router, tab: tab);
            expect(tester.widget<NavigationRail>(rail).selectedIndex, 4);
            await tapProfileControl(tester, railLabel('Requests'));
            expect(router.activeHomeTabIndex, 1);
            await tapProfileControl(tester, railLabel('Profile'));
            _expectDestination(tester, router, tab: tab);
            expect(tester.widget<NavigationRail>(rail).selectedIndex, 4);
            expect(offset(), closeTo(before, 0.1));
            if (destination == _invites) {
              expect(tester.widget<FilterChip>(accepted).selected, isTrue);
            }
          },
          surface: const Size(760, 800),
          wireFriends: 45,
        );
      },
    );
  }

  for (final (first, second) in [(_people, _invites), (_invites, _people)]) {
    testWidgets(
      'Profile navigation: opens $first and $second with Back to the same Profile',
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
