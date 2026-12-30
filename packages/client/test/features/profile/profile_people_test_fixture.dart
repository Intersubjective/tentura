import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_statements_case.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/account_case.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/no_profile_statements.dart';
import '../home/home_cold_deep_link_tab_traversal_test.dart'
    show startProfileAndNetworkHome;
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/users_fetch_by_ids_wire.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../friends/people_without_accounts_test.dart'
    show withProfilePeopleWire;

const wireProfileName = 'Ada from the server';
const newPersonName = 'Anna K.';
const _viewerId = 'Uviewer000001';

class _Platform extends Mock implements PlatformRepositoryPort {}

Future<void> withWireOwnProfile(
  WidgetTester tester,
  Future<void> Function(ProfileCubit, List<WireSent>) exercise, {
  int wireFriends = 0,
  Size surface = const Size(375, 667),
}) => withProfilePeopleWire(
  tester,
  (remote, sent) async {
    final profiles = ProfileRepository(remote);
    final realtime = buildTestRealtimeSync();
    final viewer = ProfileCubit(
      accountCase: AccountCase(
        EmptyAuthLocal(),
        EmptyAuthRemote(),
        _Platform(),
        profiles,
        env: const Env(),
        logger: Logger('ProfilePeopleWire'),
      ),
      authCase: GetIt.I<AuthCase>(),
      profileRepository: profiles,
      realtimeSyncCase: realtime.case_,
      effects: FakeUiEffectPort(),
    );
    GetIt.I.registerSingleton<ProfileCubit>(viewer);
    try {
      await viewer.stream
          .firstWhere((state) => state.profile.displayName == wireProfileName)
          .timeout(const Duration(seconds: 5));
      expect(
        sent.where((request) => request.operationName == 'UserFetchById'),
        isNotEmpty,
      );
      await exercise(viewer, sent);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await viewer.dispose();
      await profiles.dispose();
      await realtime.port.dispose();
    }
  },
  surface: surface,
  wireFriends: wireFriends,
  profileResponse: {
    '__typename': 'query_root',
    'user_by_pk': {
      ...wireUserRow(_viewerId),
      'display_name': wireProfileName,
    },
  },
);

Future<void> tapProfileControl(WidgetTester tester, Finder control) async {
  expect(control, findsOneWidget);
  await tester.ensureVisible(control);
  await tester.pumpAndSettle();
  expect(control.hitTestable(), findsOneWidget);
  await tester.tap(control.hitTestable());
  await tester.pumpAndSettle();
}

Finder personNameField(L10n l10n) => find.byWidgetPredicate(
  (widget) =>
      widget is TextField &&
      widget.decoration?.labelText == l10n.personCreateName,
  description: l10n.personCreateName,
);

Future<void> openProfileAddPerson(WidgetTester tester, L10n l10n) async {
  final profile = find.byType(ProfileScreen);
  expect(profile, findsOneWidget);
  await tapProfileControl(
    tester,
    find.descendant(
      of: profile,
      matching: find.widgetWithIcon(IconButton, Icons.person_add),
    ),
  );
  expect(find.text(l10n.personCreateTitle), findsOneWidget);
  expect(find.byType(ProfileScreen, skipOffstage: false), findsOneWidget);
}

Future<void> saveProfilePerson(WidgetTester tester, L10n l10n) async {
  await tester.enterText(personNameField(l10n), newPersonName);
  await tapProfileControl(tester, find.text(l10n.personCreateAddToMap));
  await waitForProfilePeople(tester, find.text('Anna K. is now on your map'));
}

Future<void> waitForProfilePeople(WidgetTester tester, Finder result) async {
  for (var i = 0; i < 80 && result.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(result, findsOneWidget);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void expectNoInviteWrite(List<WireSent> sent) {
  expect(
    sent.where(
      (request) => const {
        'PhantomInviteEnsure',
        'InvitationCreate',
      }.contains(request.operationName),
    ),
    isEmpty,
  );
}

void expectNoFriendsMounted() {
  expect(find.byType(FriendsScreen, skipOffstage: false), findsNothing);
}

/// Exercise the production management pages opened from a loaded Profile.
Future<void> withNestedPeople(
  WidgetTester tester,
  Future<void> Function(RootRouter router) exercise, {
  Size surface = const Size(375, 667),
  Locale locale = const Locale('en'),
  double scale = 1,
  bool invitations = false,
}) => withWireOwnProfile(tester, (_, _) async {
  GetIt.I.registerSingleton<ProfileStatementsCase>(noProfileStatements());
  final router = await startProfileAndNetworkHome(
    tester,
    locale: locale,
    scale: scale,
  );
  expect(
    find.descendant(
      of: find.byType(ProfileScreen),
      matching: find.text(wireProfileName),
    ),
    findsOneWidget,
  );
  if (invitations) {
    await router.openInvitations();
  } else {
    await router.openMyPeople();
  }
  await tester.pumpAndSettle();
  expect(find.byType(FriendsScreen), findsOneWidget);
  await exercise(router);
}, surface: surface);
