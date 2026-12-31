// #927: a cold start into a browse detail (deep link or reload of
// `#/graph/<id>`) pushes Home and the detail in one frame. Home sits under
// the detail and is never laid out, and on main the first Tab sorted Home's
// focus nodes: `RenderBox was not laid out` (TENTURA-CLIENT-54, QA
// 2026-11-01 11:16). In-app navigation lays Home out first, so it never
// crashed there. The fix builds Home's tab shell only once Home has been the
// current route.
//
// Real RootRouter (its routes, deep-link builder and browse stack), real
// HomeRoute page and shell; tab roots and the detail pages are stand-ins.
//
// #942 (warm, `_warmMatrix`): Blocked users opened from an in-app profile's
// block sheet must come up over that profile, not under it.
import 'dart:async';
import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/home/domain/entity/home_activation.dart';
import 'package:tentura/features/home/domain/entity/post_join_destination.dart';
import 'package:tentura/features/home/domain/port/home_orientation_preferences_port.dart';
import 'package:tentura/features/home/domain/port/post_join_beacon_handoff_port.dart';
import 'package:tentura/features/home/ui/bloc/home_activation_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/home/ui/screen/home_screen.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_operational_cubit.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart'
    show ProfileCubit;
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura_root/domain/enums.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../../support/a11y_focus.dart';
import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../my_work/my_work_test_support.dart';

const _detailKey = Key('927.detail');
const _networkButton = 'network page control';
const _friendsTab = 'friends tab';
const _blockedUsers = 'blocked users page';

/// A browse detail with an ordered traversal group (as the Graph's person
/// panel mounts one).
class _Detail extends StatelessWidget {
  const _Detail(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Scaffold(
    key: _detailKey,
    // Its back button pops to Home, as the real details' app bars do.
    appBar: AppBar(),
    body: FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FocusTraversalOrder(
            order: const NumericFocusOrder(0),
            child: TextButton(onPressed: () {}, child: Text('$label A')),
          ),
          FocusTraversalOrder(
            order: const NumericFocusOrder(1),
            child: TextButton(onPressed: () {}, child: Text('$label B')),
          ),
        ],
      ),
    ),
  );
}

class _Network extends StatelessWidget {
  const _Network({this.tab});

  /// The Friends tab the route asked for (`?tab=`).
  final String? tab;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ElevatedButton(
            onPressed: () {},
            child: const Text(_networkButton),
          ),
          Text('$_friendsTab: $tab'),
        ],
      ),
    ),
  );
}

class _RouterAuthCubit extends Fake implements AuthCubit {
  @override
  AuthState get state => AuthState(
    updatedAt: DateTime.utc(2026, 11),
    currentAccountId: 'U1',
  );

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _SignedOutAuthCubit extends Fake implements AuthCubit {
  @override
  AuthState get state => AuthState(updatedAt: DateTime.utc(2026, 11));

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _Settings extends Fake implements SettingsCubit {
  @override
  SettingsState get state => const SettingsState(introEnabled: false);

  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

class _Accounts implements AttentionAccountPort {
  @override
  Stream<String> get currentAccountChanges => const Stream.empty();
}

class _OrientationPreferences implements HomeOrientationPreferencesPort {
  @override
  Future<bool> isActivated({required String userId}) async => true;

  @override
  Future<bool> isOrientationDismissed({required String userId}) async => true;

  @override
  Future<OrientationDebugOverride> getDebugOverride() async =>
      OrientationDebugOverride.auto;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoInviteHandoff implements PostJoinBeaconHandoffPort {
  @override
  PostJoinDestination? readAndClear() => null;
}

PageInfo _page(String name, Widget child) =>
    PageInfo(name, builder: (_) => child);

/// Starts the app's RootRouter at [path], as a reload or a deep link does.
Future<RootRouter> _start(
  WidgetTester tester, {
  required String path,
  required Locale locale,
  bool registerNavigator = false,
  double scale = 1,
}) async {
  final homeActivation = HomeActivationCubit(_OrientationPreferences());
  final homeAttention = HomeAttentionCubit(
    buildStubAttentionCase(),
    _Accounts(),
    Logger('home-attention'),
  );
  final inbox = InboxOperationalCubit();
  final reselect = HomeTabReselectCubit();
  final effects = FakeUiEffectPort();
  final screen = ScreenCubit.local(effects);
  final postJoin = PostJoinNavigationCubit();
  if (!GetIt.I.isRegistered<AuthCubit>()) {
    GetIt.I.registerSingleton<AuthCubit>(_SignedOutAuthCubit());
  }
  GetIt.I
    ..registerSingleton<ScreenCubit>(screen)
    ..registerSingleton<HomeTabReselectCubit>(reselect)
    ..registerSingleton<InboxOperationalCubit>(inbox)
    ..registerSingleton<HomeActivationCubit>(homeActivation)
    ..registerSingleton<Logger>(Logger('home-927-cold'))
    ..registerSingleton<HomeAttentionCubit>(homeAttention)
    ..registerSingleton<PostJoinNavigationCubit>(postJoin)
    ..registerSingleton<PostJoinBeaconHandoffPort>(_NoInviteHandoff());

  if (!GetIt.I.isRegistered<UiEffectPort>()) {
    GetIt.I.registerSingleton<UiEffectPort>(effects);
  }

  final router = RootRouter(
    Logger('home-927-cold-router'),
    _RouterAuthCubit(),
    _Settings(),
    postJoin,
  )..fieldShellOverride = constellationTabShell.page;
  if (registerNavigator) {
    if (GetIt.I.isRegistered<AppNavigator>()) {
      await GetIt.I.unregister<AppNavigator>();
    }
    GetIt.I.registerSingleton<AppNavigator>(router);
  }
  tester.binding.platformDispatcher.defaultRouteNameTestValue = path;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    tester.binding.platformDispatcher.clearDefaultRouteNameTestValue();
    await homeActivation.close();
    await homeAttention.close();
    await inbox.close();
    await reselect.close();
    await screen.close();
    router.dispose();
    await GetIt.I.reset();
  });
  await tester.pumpWidget(
    MaterialApp.router(
      theme: TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      routerConfig: router.config(
        deepLinkBuilder: router.deepLinkBuilder,
        deepLinkTransformer: router.deepLinkTransformer,
        reevaluateListenable: router.reevaluateListenable,
        includePrefixMatches: false,
      ),
      builder: (context, child) => TenturaResponsiveScope(
        child: registerNavigator
            ? MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: MultiBlocProvider(
                  providers: [
                    BlocProvider<ProfileCubit>.value(
                      value: GetIt.I<ProfileCubit>(),
                    ),
                    BlocProvider<PresenceCubit>.value(value: _Presence()),
                    BlocProvider<ScreenCubit>.value(value: screen),
                  ],
                  child: child!,
                ),
              )
            : child!,
      ),
    ),
  );
  await _settle(tester);
  return router;
}

class _Presence extends Fake implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};
  @override
  Stream<Map<String, UserPresenceStatus>> get stream => const Stream.empty();
}

/// Real Home and its production Profile and People pages, without unrelated
/// tab content. Callers supply the profile and people services.
Future<RootRouter> startProfileAndNetworkHome(
  WidgetTester tester, {
  String path = kPathProfile,
  Locale locale = const Locale('en'),
  double scale = 1,
}) async {
  final pages = [
    MyWorkRoute.page,
    ConversationsRoute.page,
    InboxRoute.page,
    ConstellationRoute.page,
  ];
  MyWorkRoute.page = _page(MyWorkRoute.name, const SizedBox.shrink());
  ConversationsRoute.page = _page(
    ConversationsRoute.name,
    const SizedBox.shrink(),
  );
  InboxRoute.page = _page(InboxRoute.name, const SizedBox.shrink());
  ConstellationRoute.page = _page(
    ConstellationRoute.name,
    const SizedBox.shrink(),
  );
  addTearDown(() {
    MyWorkRoute.page = pages[0];
    ConversationsRoute.page = pages[1];
    InboxRoute.page = pages[2];
    ConstellationRoute.page = pages[3];
  });
  return _start(
    tester,
    path: path,
    locale: locale,
    scale: scale,
    registerNavigator: true,
  );
}

/// Cold details use the real Home shell and lightweight landing pages.
Future<RootRouter> startPeopleTagsHome(WidgetTester tester) async {
  final friends = FriendsRoute.page;
  final profile = ProfileRoute.page;
  final work = MyWorkRoute.page;
  FriendsRoute.page = _page(
    FriendsRoute.name,
    const Scaffold(body: Text('People landing')),
  );
  ProfileRoute.page = _page(
    ProfileRoute.name,
    const Scaffold(body: Text('Profile landing')),
  );
  MyWorkRoute.page = _page(MyWorkRoute.name, const SizedBox.shrink());
  addTearDown(() {
    FriendsRoute.page = friends;
    ProfileRoute.page = profile;
    MyWorkRoute.page = work;
  });
  return _start(tester, path: kPathPeopleTags, locale: const Locale('en'));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Cold start into a browse detail: the reported state, Home mounted under
/// the detail and never shown.
Future<RootRouter> _coldStart(
  WidgetTester tester, {
  required String path,
  required Locale locale,
}) async {
  final router = await _start(tester, path: path, locale: locale);
  expect(find.byKey(_detailKey), findsOneWidget);
  expect(find.byType(HomeScreen), findsNothing, reason: 'Home is covered');
  expect(
    find.byType(HomeScreen, skipOffstage: false),
    findsOneWidget,
    reason: 'Home is mounted under the detail',
  );
  return router;
}

/// Home is shown and laid out with its whole shell: [nav] (rail or bottom
/// bar) and the nested People page.
void _expectHomeShell(
  WidgetTester tester,
  Finder nav, {
  required bool compact,
}) {
  expect(find.byKey(_detailKey), findsNothing);
  final shell = find.byType(HomeRailLayout);
  expect(shell, findsOneWidget, reason: 'Home shell is built');
  expect(tester.renderObject<RenderBox>(shell).hasSize, isTrue);
  if (compact) {
    expect(
      nav,
      findsNothing,
      reason: 'nested People covers compact navigation',
    );
  } else {
    expect(nav, findsOneWidget);
    expect(tester.widget<NavigationRail>(nav).selectedIndex, 4);
  }
  expect(
    find.text(_networkButton),
    findsOneWidget,
    reason: 'People under Profile',
  );
}

/// A semantics node says it has focus: on the web the browser's focus (and
/// the screen reader's) follows Flutter's primaryFocus to this stop. Returns
/// the stop as the screen reader names it; [seen] are the earlier stops.
String _expectSemanticsFocus(String stop, [List<String> seen = const []]) {
  final nodes = focusedSemanticsNodes();
  expect(
    nodes,
    isNotEmpty,
    reason:
        '$stop focused ${FocusManager.instance.primaryFocus}, but no '
        'semantics node says it has focus. Stops so far: $seen',
  );
  return nodes.map(describeSemanticsNode).join(' + ');
}

bool _isUnder(BuildContext context, Element ancestor) {
  if (context == ancestor) return true;
  var found = false;
  context.visitAncestorElements((e) {
    if (e == ancestor) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

bool _focusUnder(Finder finder) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  final target = finder.evaluate();
  return target.isNotEmpty && _isUnder(focused, target.single);
}

bool _focusInDetail() => _focusUnder(find.byKey(_detailKey));

/// On the web, a Tab while the app has no focus first moves the browser's
/// focus into the Flutter view, which reports it as a view focus change.
Future<void> _enterViewIfUnfocused(
  WidgetTester tester, {
  required bool forward,
}) async {
  final focus = FocusManager.instance.primaryFocus;
  if (focus != null && focus != FocusManager.instance.rootScope) return;
  tester.binding.handleViewFocusChanged(
    ViewFocusEvent(
      viewId: tester.view.viewId,
      state: ViewFocusState.focused,
      direction: forward
          ? ViewFocusDirection.forward
          : ViewFocusDirection.backward,
    ),
  );
  await tester.pump();
}

Future<void> _tab(WidgetTester tester, {required bool shift}) async {
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pump();
}

/// The first two Tabs (or Shift+Tabs) after the cold start: none throws,
/// the first already lands in the detail, and focus stays there.
Future<void> _firstTabsLandInDetail(
  WidgetTester tester, {
  required bool shift,
}) async {
  await _enterViewIfUnfocused(tester, forward: !shift);
  await _tab(tester, shift: shift);
  expect(tester.takeException(), isNull, reason: 'first Tab threw');
  final firstStop = FocusManager.instance.primaryFocus;
  final firstLanded = _focusInDetail();
  // With the bug the first Tab lands in the covered Home's «Skip to
  // content» and the second throws `RenderBox was not laid out`.
  await _tab(tester, shift: shift);
  expect(tester.takeException(), isNull, reason: 'second Tab threw');
  expect(firstLanded, isTrue, reason: 'the first Tab lands in the detail');
  expect(
    _focusInDetail(),
    isTrue,
    reason: 'Tab stays in the visible detail',
  );

  // The screen reader's focus at both stops. Semantics goes on only now:
  // with it on while the bug threw, the run hung instead of failing. The
  // first stop is checked by stepping back to it.
  final semantics = tester.ensureSemantics();
  try {
    await tester.pump();
    await tester.pump();
    final second = _expectSemanticsFocus('second Tab');
    await _tab(tester, shift: !shift);
    expect(tester.takeException(), isNull, reason: 'stepping back threw');
    expect(
      FocusManager.instance.primaryFocus,
      same(firstStop),
      reason: 'stepping back returns to the first stop',
    );
    _expectSemanticsFocus('first Tab', [second]);
  } finally {
    semantics.dispose();
  }
}

void _matrix({
  required String name,
  required Locale locale,
  required Future<void> Function(WidgetTester) surface,
  required Finder nav,
  // The phone keeps a branch's pushed detail full-screen: no bottom bar.
  required bool navHiddenOnBranchDetail,
}) {
  testWidgets(
    'bare Home selects Field and accepts the first Tab key on $name',
    (
      tester,
    ) async {
      await surface(tester);
      final router = await _start(tester, path: kPathHome, locale: locale);
      expect(nav, findsOneWidget);
      await _tab(tester, shift: false);
      expect(tester.takeException(), isNull);
      expect(router.currentUrl, kPathConstellation);
      expect(router.innerRouterOf<TabsRouter>(HomeRoute.name)!.activeIndex, 2);
    },
  );

  group('#927 cold deep link, $name', () {
    testWidgets(
      'legacy graph URL opens the Field tab without the trust-graph screen',
      (tester) async {
        await surface(tester);
        final router = await _start(
          tester,
          path: '$kPathGraph/U2',
          locale: locale,
        );
        expect(find.byKey(_detailKey), findsNothing);
        expect(router.navigationHistory.urlState.url, kPathConstellation);
        expect(
          router.innerRouterOf<TabsRouter>(HomeRoute.name)!.activeIndex,
          HomeTabSpec.forTab(HomeTab.constellation).index,
        );
      },
    );

    testWidgets('profile: the first Tab lands in the profile, no throw', (
      tester,
    ) async {
      await surface(tester);
      await _coldStart(tester, path: '$kPathProfileView/U2', locale: locale);
      await _firstTabsLandInDetail(tester, shift: false);
    });

    testWidgets('request: the first Tab lands in the request, no throw', (
      tester,
    ) async {
      await surface(tester);
      await _coldStart(tester, path: '$kPathBeaconView/B1', locale: locale);
      await _firstTabsLandInDetail(tester, shift: false);
    });

    testWidgets(
      'Profile navigation: a covered Home opens Blocked users above People',
      (
        tester,
      ) async {
        await surface(tester);
        final router = await _coldStart(
          tester,
          path: '$kPathProfileView/U2',
          locale: locale,
        );

        unawaited(router.openBlockedUsers());
        await _settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.byKey(_detailKey), findsNothing);
        expect(find.text(_blockedUsers), findsOneWidget);
        final shell = find.byType(HomeRailLayout);
        expect(shell, findsOneWidget, reason: 'Home shell is built');
        expect(tester.renderObject<RenderBox>(shell).hasSize, isTrue);
        expect(
          router.innerRouterOf<TabsRouter>(HomeRoute.name)!.activeIndex,
          4,
        );
        expect(nav, navHiddenOnBranchDetail ? findsNothing : findsOneWidget);

        // Back from Blocked users lands on nested People.
        await router.maybePopTop();
        await _settle(tester);
        expect(tester.takeException(), isNull);
        _expectHomeShell(tester, nav, compact: navHiddenOnBranchDetail);
        await router.maybePopTop();
        await _settle(tester);
        expect(find.text('my profile'), findsOneWidget);
      },
    );

    testWidgets('in-app: Home stays built and laid out under the Graph', (
      tester,
    ) async {
      await surface(tester);
      final router = await _start(tester, path: kPathNetwork, locale: locale);
      _expectHomeShell(tester, nav, compact: navHiddenOnBranchDetail);

      unawaited(router.push(GraphRoute(focus: 'U2')));
      await _settle(tester);
      expect(find.byKey(_detailKey), findsOneWidget);
      final shell = find.byType(HomeRailLayout, skipOffstage: false);
      expect(shell, findsOneWidget, reason: 'never a placeholder');
      expect(tester.renderObject<RenderBox>(shell).hasSize, isTrue);
      expect(find.text(_networkButton, skipOffstage: false), findsOneWidget);
      await _firstTabsLandInDetail(tester, shift: false);
    });
  });
}

/// #942: a profile opened in-app (Home already shown) whose block sheet
/// links to Blocked users. The warm path pops the routes above Home first, as
/// `openInvitations` does, so Blocked users is not hidden under the profile.
void _warmMatrix({
  required String name,
  required Locale locale,
  required Future<void> Function(WidgetTester) surface,
  required Finder nav,
  required bool navHiddenOnBranchDetail,
}) {
  // Where the in-app profile was opened from: the People list (Network)
  // pushes it straight over Home; the Graph and a request push it over
  // themselves.
  const origins = <String, List<String>>{
    'People list': ['$kPathProfileView/U2'],
    'Graph': ['$kPathGraph/U2', '$kPathProfileView/U2'],
    'request': ['$kPathBeaconView/B1', '$kPathProfileView/U2'],
  };

  Future<RootRouter> openProfileInApp(
    WidgetTester tester,
    List<String> paths,
  ) async {
    await surface(tester);
    final router = await _start(tester, path: kPathNetwork, locale: locale);
    _expectHomeShell(tester, nav, compact: navHiddenOnBranchDetail);
    for (final path in paths) {
      unawaited(router.pushPath(path));
      await _settle(tester);
    }
    expect(tester.takeException(), isNull);
    expect(find.text('profile A'), findsOneWidget, reason: 'profile on top');
    return router;
  }

  for (final overlay in ['Home', 'profile and sheet', 'graph and sheet']) {
    for (final target in [
      'People',
      'Invitations',
      'People without accounts',
      'Blocked users',
    ]) {
      testWidgets('Profile navigation: $target from $overlay at $name', (
        tester,
      ) async {
        await surface(tester);
        final router = await _start(tester, path: kPathMyWork, locale: locale);
        if (overlay != 'Home') {
          unawaited(
            router.push(
              overlay.startsWith('profile')
                  ? ProfileViewRoute(id: 'U2')
                  : GraphRoute(focus: 'U2'),
            ),
          );
          await _settle(tester);
          final detail = find.byKey(_detailKey);
          expect(detail, findsOneWidget);
          unawaited(
            showModalBottomSheet<void>(
              context: tester.element(detail),
              builder: (_) => const Text('sheet'),
            ),
          );
          await _settle(tester);
          expect(find.text('sheet'), findsOneWidget);
        }
        final AppNavigator navigator = router;
        unawaited(switch (target) {
          'People' => navigator.openMyPeople(),
          'Invitations' => navigator.openInvitations(),
          'People without accounts' => navigator.openPeopleWithoutAccounts(),
          _ => navigator.openBlockedUsers(),
        });
        await _settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('sheet', skipOffstage: false), findsNothing);
        expect(find.byKey(_detailKey, skipOffstage: false), findsNothing);
        expect(router.stackData.map((r) => r.name), [HomeRoute.name]);
        final tabs = router.innerRouterOf<TabsRouter>(HomeRoute.name)!;
        final blocked = target == 'Blocked users';
        expect(tabs.activeIndex, 4);
        expect(tabs.current.name, meTabShell.name);
        List<String> stack() =>
            tabs.stackRouterOfIndex(4)!.stackData.map((r) => r.name).toList();
        expect(stack(), [
          ProfileRoute.name,
          FriendsRoute.name,
          if (blocked) BlockedUsersRoute.name,
        ]);
        if (blocked) {
          if (!navHiddenOnBranchDetail) {
            expect(tester.widget<NavigationRail>(nav).selectedIndex, 4);
          }
          expect(find.text(_blockedUsers), findsOneWidget);
          expect(nav, navHiddenOnBranchDetail ? findsNothing : findsOneWidget);
          await router.maybePopTop();
          await _settle(tester);
        }
        _expectHomeShell(tester, nav, compact: navHiddenOnBranchDetail);
        final tab = switch (target) {
          'Invitations' => 'invitations',
          'People without accounts' => 'people-without-accounts',
          _ => null,
        };
        expect(find.text('$_friendsTab: $tab'), findsOneWidget);
        if (target == 'People') {
          unawaited(navigator.openInvitations());
          await _settle(tester);
          expect(find.text('$_friendsTab: invitations'), findsOneWidget);
          expect(stack(), [ProfileRoute.name, FriendsRoute.name]);
        }
        await router.maybePopTop();
        await _settle(tester);
        expect(stack(), [ProfileRoute.name]);
        expect(find.text('my profile'), findsOneWidget);
        expect(nav, findsOneWidget);
      });
    }
  }

  group('#942 in-app profile, $name', () {
    for (final MapEntry(key: origin, value: paths) in origins.entries) {
      testWidgets(
        'from the $origin, open blocked users: Blocked users is shown, '
        'Back goes to Friends',
        (tester) async {
          final router = await openProfileInApp(tester, paths);

          unawaited(router.openBlockedUsers());
          await _settle(tester);
          expect(tester.takeException(), isNull);
          expect(
            find.text(_blockedUsers),
            findsOneWidget,
            reason: 'Blocked users is visible, not under the profile',
          );
          expect(find.byKey(_detailKey), findsNothing);
          expect(router.stackData.map((r) => r.name), [HomeRoute.name]);
          expect(
            router.innerRouterOf<TabsRouter>(HomeRoute.name)!.activeIndex,
            4,
          );
          expect(nav, navHiddenOnBranchDetail ? findsNothing : findsOneWidget);

          // Back from Blocked users lands on nested People.
          await router.maybePopTop();
          await _settle(tester);
          expect(tester.takeException(), isNull);
          expect(find.text(_blockedUsers), findsNothing);
          _expectHomeShell(tester, nav, compact: navHiddenOnBranchDetail);
        },
      );
    }

    testWidgets(
      'Profile management opens the People list above no other root route',
      (tester) async {
        final router = await openProfileInApp(tester, origins['Graph']!);
        final navigator = router as AppNavigator;
        // Dynamic until the new intent is available on the interface.
        unawaited((navigator as dynamic).openMyPeople() as Future<void>);
        await _settle(tester);
        expect(tester.takeException(), isNull);
        _expectHomeShell(tester, nav, compact: navHiddenOnBranchDetail);
        expect(router.stackData.map((r) => r.name), [HomeRoute.name]);
        expect(find.text('$_friendsTab: null'), findsOneWidget);
        expect(
          router.activeHomeTabIndex,
          4,
        );
      },
    );

    testWidgets('open invitations: Network › Invitations is shown', (
      tester,
    ) async {
      final router = await openProfileInApp(tester, origins['Graph']!);

      unawaited(router.openInvitations());
      await _settle(tester);
      expect(tester.takeException(), isNull);
      _expectHomeShell(tester, nav, compact: navHiddenOnBranchDetail);
      expect(router.stackData.map((r) => r.name), [HomeRoute.name]);
      expect(find.text('$_friendsTab: $kHomeTabInvitations'), findsOneWidget);
    });
  });
}

void main() {
  late Map<String, PageInfo> saved;

  setUpAll(() {
    saved = {
      MyWorkRoute.name: MyWorkRoute.page,
      ConversationsRoute.name: ConversationsRoute.page,
      InboxRoute.name: InboxRoute.page,
      ConstellationRoute.name: ConstellationRoute.page,
      FriendsRoute.name: FriendsRoute.page,
      ProfileRoute.name: ProfileRoute.page,
      GraphRoute.name: GraphRoute.page,
      ProfileViewRoute.name: ProfileViewRoute.page,
      BeaconViewRoute.name: BeaconViewRoute.page,
      BeaconViewOperationalRoute.name: BeaconViewOperationalRoute.page,
      BlockedUsersRoute.name: BlockedUsersRoute.page,
    };
    const empty = SizedBox.shrink();
    MyWorkRoute.page = _page(MyWorkRoute.name, empty);
    ConversationsRoute.page = _page(ConversationsRoute.name, empty);
    InboxRoute.page = _page(InboxRoute.name, empty);
    ConstellationRoute.page = _page(ConstellationRoute.name, empty);
    FriendsRoute.page = PageInfo(
      FriendsRoute.name,
      builder: (data) => _Network(
        tab: data
            .argsAs<FriendsRouteArgs>(
              orElse: () => FriendsRouteArgs(
                initialTab: data.queryParams.optString('tab'),
              ),
            )
            .initialTab,
      ),
    );
    ProfileRoute.page = _page(
      ProfileRoute.name,
      const Scaffold(body: Text('my profile')),
    );
    GraphRoute.page = _page(GraphRoute.name, const _Detail('graph'));
    ProfileViewRoute.page = _page(
      ProfileViewRoute.name,
      const _Detail('profile'),
    );
    // As in the app: the request route only hosts its child router, and the
    // request's page (app bar and controls) is the operational child. An
    // empty child would hold the route's initial focus with nothing to Tab
    // to, a state the app never produces.
    BeaconViewRoute.page = _page(BeaconViewRoute.name, const AutoRouter());
    BeaconViewOperationalRoute.page = _page(
      BeaconViewOperationalRoute.name,
      const _Detail('request'),
    );
    BlockedUsersRoute.page = _page(
      BlockedUsersRoute.name,
      const Scaffold(body: Text(_blockedUsers)),
    );
  });

  tearDownAll(() {
    MyWorkRoute.page = saved[MyWorkRoute.name]!;
    ConversationsRoute.page = saved[ConversationsRoute.name]!;
    InboxRoute.page = saved[InboxRoute.name]!;
    ConstellationRoute.page = saved[ConstellationRoute.name]!;
    FriendsRoute.page = saved[FriendsRoute.name]!;
    ProfileRoute.page = saved[ProfileRoute.name]!;
    GraphRoute.page = saved[GraphRoute.name]!;
    ProfileViewRoute.page = saved[ProfileViewRoute.name]!;
    BeaconViewRoute.page = saved[BeaconViewRoute.name]!;
    BeaconViewOperationalRoute.page = saved[BeaconViewOperationalRoute.name]!;
    BlockedUsersRoute.page = saved[BlockedUsersRoute.name]!;
  });

  setUp(() async => GetIt.I.reset());

  _matrix(
    name: 'desktop 1280x800 (en)',
    locale: const Locale('en'),
    nav: find.byType(NavigationRail),
    navHiddenOnBranchDetail: false,
    surface: (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    },
  );
  _matrix(
    name: 'phone 375x667 (ru)',
    locale: const Locale('ru'),
    nav: find.byType(HomeBottomNavigationBar),
    navHiddenOnBranchDetail: true,
    surface: (tester) async {
      await usePhoneSurface(tester);
      // MediaQuery follows the view: the bottom-bar (compact) Home shell.
      tester.view
        ..physicalSize = kPhoneSurface
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    },
  );
  _warmMatrix(
    name: 'desktop 1280x800 (en)',
    locale: const Locale('en'),
    nav: find.byType(NavigationRail),
    navHiddenOnBranchDetail: false,
    surface: (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    },
  );
  _warmMatrix(
    name: 'phone 375x667 (ru)',
    locale: const Locale('ru'),
    nav: find.byType(HomeBottomNavigationBar),
    navHiddenOnBranchDetail: true,
    surface: (tester) async {
      await usePhoneSurface(tester);
      // MediaQuery follows the view: the bottom-bar (compact) Home shell.
      tester.view
        ..physicalSize = kPhoneSurface
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    },
  );
}
