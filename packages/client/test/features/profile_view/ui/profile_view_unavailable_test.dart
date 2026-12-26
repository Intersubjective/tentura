import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/block/domain/entity/user_block.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/features/profile/domain/exception.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_shared_beacons_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_statements_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/features/profile_view/ui/widget/blocked_profile_view_body.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/widget/profile_app_bar_title.dart';
import 'package:tentura/ui/widget/share_code_icon_button.dart';

import '../../../support/fake_app_navigator.dart';
import '../../../support/mock_stack_router_scope.dart';
import '../../../support/people_tags_widget_harness.dart';
import '../../../support/popup_menu_geometry.dart';
import '../../../support/profile_reach_wire.dart';
import '../../../support/profile_screen_harness.dart';
import '../../../support/remote_wire_harness.dart';

const _target = Profile(
  id: 'U-target',
  displayName: 'Ada',
  myVote: 1,
  isMutualFriend: true,
  score: 1,
  rScore: 1,
);
final _path = '$kPathProfileView/${_target.id}';
const _priorPage = 'People directory';
const _deadline = Duration(seconds: 5);

enum _Read { found, absent, busy }

class _ProfileLink {
  _ProfileLink(this.read);

  _Read read;
  List<BlockIntent> blocks = [];
  Completer<void>? responseGate;
  final calls = <WireSent>[];
  late final ProfileViewCubit cubit;
  final navKey = GlobalKey<NavigatorState>();

  Future<void> start(WidgetTester tester, {bool pending = false}) async {
    await tester.runAsync(() async {
      final requested = Completer<void>();
      if (pending) responseGate = Completer<void>();
      await withRemoteWire(
        {},
        calls,
        (remote) async {
          final profiles = ProfileRepository(remote);
          addTearDown(profiles.dispose);
          cubit = createWireProfileCubit(
            _target.id,
            profiles,
            blockList: () => blocks,
          );
          if (pending) {
            await requested.future.timeout(_deadline);
          } else {
            await completed();
          }
        },
        deferClose: addTearDown,
        errorFor: (_) => read == _Read.busy
            ? {
                'message': 'admission denied for this read',
                'extensions': {'code': 'RETRY_LATER'},
              }
            : null,
        responseFor: (call) async {
          expect(call.operationName, 'UserFetchById');
          expect(call.variables['id'], _target.id);
          if (!requested.isCompleted) requested.complete();
          await responseGate?.future;
          return read == _Read.found
              ? profileReachWire(_target)
              : {
                  '__typename': 'query_root',
                  'user_by_pk': null,
                };
        },
      );
    });
  }

  Future<void> completed() async {
    if (!cubit.state.isLoading) return;
    await cubit.stream
        .firstWhere((state) => !state.isLoading)
        .timeout(_deadline);
  }

  Future<void> open(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    bool pending = false,
  }) async {
    final viewer = LoadedOwnProfile(const Profile(id: 'U-viewer'));
    final shared = EmptySharedRequests();
    addTearDown(viewer.close);
    addTearDown(shared.close);
    final appNavigator = _AppNavigator(navKey);
    GetIt.I.pushNewScope(
      init: (scope) => scope
        ..registerSingleton<ProfileCubit>(viewer)
        ..registerSingleton<AppNavigator>(appNavigator),
    );
    addTearDown(GetIt.I.popScope);
    registerEmptyPeopleTags();
    await tester.pumpWidget(
      profileTestApp(
        viewer: viewer,
        locale: locale,
        home: Builder(
          builder: (context) => Navigator(
            key: navKey,
            onGenerateRoute: (settings) => MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => settings.name == _path
                  ? wrapWithMockStackRouter(
                      router: _Stack(navKey),
                      MultiBlocProvider(
                        providers: [
                          BlocProvider<ProfileViewCubit>.value(value: cubit),
                          BlocProvider<ProfileStatementsCubit>(
                            create: (_) => NoStatements(),
                          ),
                          BlocProvider<ProfileSharedBeaconsCubit>.value(
                            value: shared,
                          ),
                        ],
                        child: ProfileViewScreen(
                          id: settings.name!.split('/').last,
                        ),
                      ),
                    )
                  : const Scaffold(body: Text(_priorPage)),
            ),
          ),
        ),
      ),
    );
    navKey.currentState!.pushNamed<void>(_path);
    if (pending) {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
    } else {
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
    expect(find.byType(ProfileViewScreen), findsOneWidget);
  }

  Future<void> refresh(WidgetTester tester, _Read next) async {
    read = next;
    await tester.runAsync(() => cubit.fetch().timeout(_deadline));
    await tester.pumpAndSettle();
  }
}

class _Stack extends MockStackRouterScope {
  _Stack(this.navigator);
  final GlobalKey<NavigatorState> navigator;

  @override
  AutoRoutePage<dynamic>? get topPage => null;

  @override
  Future<bool> maybePopTop<T extends Object?>([T? result]) => maybePop(result);

  @override
  Future<bool> maybePop<T extends Object?>([T? result]) =>
      navigator.currentState!.maybePop(result);
}

class _AppNavigator extends FakeAppNavigator {
  _AppNavigator(this.key);
  final GlobalKey<NavigatorState> key;

  @override
  Future<void> popOrGoHome([Object? result]) async {
    await key.currentState!.maybePop(result);
  }
}

Finder _send(Locale locale) =>
    find.widgetWithText(FilledButton, lookupL10n(locale).profileSendRequestTo);

void _expectNoIdentityActions(Locale locale) {
  final l10n = lookupL10n(locale);
  final screen = find.byType(ProfileViewScreen);
  for (final action in [
    _send(locale),
    find.text(l10n.profileRequestOptions),
    find.byType(Switch),
    find.byType(ProfileViewNetworkGroup),
    find.byType(TenturaMenuTile),
    overflowMenuButton,
    find.byType(ShareCodeIconButton),
    find.text(l10n.renameContactMenuItem),
    find.text(l10n.blockUserMenuItem),
    find.text(l10n.peopleTagsAddToTag),
  ]) {
    expect(inside(screen, action), findsNothing);
  }
}

void _expectLoadedActions() {
  expect(_send(const Locale('en')).hitTestable(), findsOneWidget);
  expect(find.byType(Switch).hitTestable(), findsOneWidget);
}

void _expectUnavailable(WidgetTester tester, Locale locale, Object error) {
  expectLocalizedUnavailablePanel(tester, locale);
  expect(identityHeader, findsNothing);
  _expectNoIdentityActions(locale);
  expect(find.textContaining(error.toString()), findsNothing);
  expect(find.textContaining('ProfileFetchException'), findsNothing);
}

void main() {
  for (final locale in const [Locale('en'), Locale('ru')]) {
    testWidgets(
      'a missing profile link offers localized unavailable copy and no personal actions (${locale.languageCode})',
      (tester) async {
        if (locale.languageCode == 'ru') {
          useProfileViewport(tester, const Size(375, 667), scale: 1.3);
        }
        final link = _ProfileLink(_Read.absent);
        await link.start(tester);
        expect(link.calls, hasLength(1));
        final error = link.cubit.state.loadError;
        expect(error, isA<ProfileFetchException>());
        await link.open(tester, locale: locale);
        _expectUnavailable(tester, locale, error!);
      },
    );
  }

  testWidgets('Back in an unavailable profile returns to the preceding route', (
    tester,
  ) async {
    final link = _ProfileLink(_Read.absent);
    await link.start(tester);
    await link.open(tester);
    expect(find.text(_priorPage), findsNothing);
    final back = unavailableBack(const Locale('en')).hitTestable();
    expect(back, findsOneWidget);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.byType(ProfileViewScreen), findsNothing);
    expect(find.text(_priorPage).hitTestable(), findsOneWidget);
  });

  testWidgets(
    'Retry after a temporary first-read failure loads the profile and its actions',
    (tester) async {
      final link = _ProfileLink(_Read.busy);
      await link.start(tester);
      expect(link.calls, hasLength(1));
      expect(link.cubit.state.loadError, isA<RemoteApiRetryLaterException>());
      await link.open(tester);
      final retry = find
          .text(lookupL10n(const Locale('en')).myWorkRetry)
          .hitTestable();
      expect(retry, findsOneWidget);
      link.read = _Read.found;
      await tester.runAsync(() async {
        await tester.tap(retry);
        await link.completed();
      });
      await tester.pumpAndSettle();
      expect(link.calls, hasLength(2));
      expect(identityHeader, findsOneWidget);
      _expectLoadedActions();
    },
  );

  testWidgets('a pending first lookup exposes no name or personal actions', (
    tester,
  ) async {
    final link = _ProfileLink(_Read.found);
    await link.start(tester, pending: true);
    try {
      await link.open(tester, pending: true);
      expect(link.cubit.state.isLoading, isTrue);
      expect(find.byType(ProfileAppBarTitle), findsNothing);
      expect(identityHeader, findsNothing);
      _expectNoIdentityActions(const Locale('en'));
    } finally {
      await tester.runAsync(() async {
        link.responseGate!.complete();
        await link.completed();
      });
    }
  });

  testWidgets(
    'a profile that disappears on refresh replaces its actions with unavailable content',
    (tester) async {
      final link = _ProfileLink(_Read.found);
      await link.start(tester);
      await link.open(tester);
      _expectLoadedActions();
      await link.refresh(tester, _Read.absent);
      expect(link.calls, hasLength(2));
      final error = link.cubit.state.loadError;
      expect(error, isA<ProfileFetchException>());
      _expectUnavailable(tester, const Locale('en'), error!);
    },
  );

  testWidgets(
    'a temporary refresh failure retains the loaded identity and its actions',
    (tester) async {
      final link = _ProfileLink(_Read.found);
      await link.start(tester);
      await link.open(tester);
      _expectLoadedActions();
      await link.refresh(tester, _Read.busy);
      expect(link.calls, hasLength(2));
      _expectLoadedActions();
      expect(
        inside(identityHeader, find.text(_target.displayName)),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'known blocked targets keep Unblock; a missing target with no block gets unavailable content',
    (tester) async {
      final link = _ProfileLink(_Read.absent)
        ..blocks = [const BlockIntent(blocked: _target)];
      await link.start(tester);
      await link.open(tester);
      expect(find.byType(BlockedProfileViewBody), findsOneWidget);
      expect(
        find
            .text(lookupL10n(const Locale('en')).unblockUserMenuItem)
            .hitTestable(),
        findsOneWidget,
      );
      expect(unavailablePanel, findsNothing);
      expect(identityHeader, findsNothing);

      final unlisted = _ProfileLink(_Read.absent);
      await unlisted.start(tester);
      await unlisted.open(tester);
      expect(find.byType(BlockedProfileViewBody), findsNothing);
      final error = unlisted.cubit.state.loadError;
      expect(error, isA<ProfileFetchException>());
      _expectUnavailable(tester, const Locale('en'), error!);
    },
  );
}
