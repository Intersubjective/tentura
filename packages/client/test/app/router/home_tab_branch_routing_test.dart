import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/app/router/unknown_hash_route_notice.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/home/domain/entity/post_join_destination.dart';
import 'package:tentura/features/home/domain/port/post_join_beacon_handoff_port.dart';
import 'package:tentura/features/home/ui/widget/home_post_join_listener.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_bus.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_dispatcher.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';

final class _FakeAuthCubit extends Fake implements AuthCubit {
  _FakeAuthCubit()
    : _state = AuthState(
        updatedAt: DateTime(2026),
        currentAccountId: 'U1',
      );

  final AuthState _state;

  @override
  AuthState get state => _state;

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

final class _FakeSettingsCubit extends Fake implements SettingsCubit {
  @override
  SettingsState get state => const SettingsState(introEnabled: false);

  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

final class _NoLandingHandoff implements PostJoinBeaconHandoffPort {
  @override
  PostJoinDestination? readAndClear() => null;
}

class _TestHomeShell extends StatelessWidget {
  const _TestHomeShell({required this.handlePostJoin});

  final bool handlePostJoin;

  @override
  Widget build(BuildContext context) => AutoTabsRouter(
    routes: [for (final spec in HomeTabSpec.all) spec.shell()],
    duration: Duration.zero,
    transitionBuilder: (_, child, _) => child,
    builder: (context, child) => handlePostJoin
        ? HomePostJoinListener(tabsRouter: context.tabsRouter, child: child)
        : child,
  );
}

PageInfo _labelPage(String name, String label) => PageInfo(
  name,
  builder: (_) => Text(label, textDirection: TextDirection.ltr),
);

int _countRoutePages(List<AutoRoute> routes, String name) {
  var count = 0;
  for (final route in routes) {
    if (route.page.name == name) count++;
    if (route.children case final children?) {
      count += _countRoutePages(children, name);
    }
  }
  return count;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late RootRouter router;
  late PostJoinNavigationCubit postJoin;
  UiEffectBus? effects;
  var requestsBuilds = 0;
  late PageInfo homePage;
  late PageInfo workPage;
  late PageInfo conversationsPage;
  late PageInfo inboxPage;
  late PageInfo updatesPage;
  late PageInfo friendsPage;
  late PageInfo blockedPage;
  late PageInfo forwardPage;
  late PageInfo constellationPage;
  late PageInfo mePage;
  late PageInfo profilePage;
  late PageInfo beaconViewPage;
  late PageInfo postViewPage;
  late PageInfo beaconViewOperationalPage;
  late PageInfo graphPage;
  late PageInfo forwardsGraphPage;
  late PageInfo genealogyPage;
  late PageInfo ratingPage;
  late PageInfo rejectedPage;
  late PageInfo authPage;
  late PageInfo invitePage;

  setUpAll(() {
    homePage = HomeRoute.page;
    workPage = MyWorkRoute.page;
    conversationsPage = ConversationsRoute.page;
    inboxPage = InboxRoute.page;
    updatesPage = UpdatesRoute.page;
    friendsPage = FriendsRoute.page;
    blockedPage = BlockedUsersRoute.page;
    forwardPage = PersonForwardRoute.page;
    BlockedUsersRoute.page = _labelPage(BlockedUsersRoute.name, 'blocked');
    PersonForwardRoute.page = _labelPage(PersonForwardRoute.name, 'forward');
    constellationPage = ConstellationRoute.page;
    mePage = ProfileRoute.page;
    profilePage = ProfileViewRoute.page;
    beaconViewPage = BeaconViewRoute.page;
    postViewPage = PostViewRoute.page;
    beaconViewOperationalPage = BeaconViewOperationalRoute.page;
    graphPage = GraphRoute.page;
    forwardsGraphPage = ForwardsGraphRoute.page;
    genealogyPage = InviteGenealogyRoute.page;
    ratingPage = RatingRoute.page;
    rejectedPage = InboxRejectedRoute.page;
    authPage = AuthLoginRoute.page;
    invitePage = AcceptInviteRoute.page;

    HomeRoute.page = PageInfo(
      HomeRoute.name,
      builder: (_) => _TestHomeShell(handlePostJoin: effects != null),
    );
    MyWorkRoute.page = PageInfo(
      MyWorkRoute.name,
      builder: (_) {
        requestsBuilds++;
        return const Text('work-root', textDirection: TextDirection.ltr);
      },
    );
    ConversationsRoute.page = _labelPage(
      ConversationsRoute.name,
      'conversations-root',
    );
    InboxRoute.page = _labelPage(InboxRoute.name, 'inbox-root');
    UpdatesRoute.page = _labelPage(UpdatesRoute.name, 'updates-root');
    FriendsRoute.page = _labelPage(FriendsRoute.name, 'network-root');
    ConstellationRoute.page = _labelPage(
      ConstellationRoute.name,
      'constellation-root',
    );
    ProfileRoute.page = _labelPage(ProfileRoute.name, 'me-root');
    ProfileViewRoute.page = PageInfo(
      ProfileViewRoute.name,
      builder: (data) => Text(
        'profile:${data.inheritedPathParams.getString('id', '')}',
        textDirection: TextDirection.ltr,
      ),
    );
    BeaconViewRoute.page = PageInfo(
      BeaconViewRoute.name,
      builder: (data) => Column(
        children: [
          Text(
            'request:${data.inheritedPathParams.getString('id', '')}',
            textDirection: TextDirection.ltr,
          ),
          const Expanded(child: AutoRouter()),
        ],
      ),
    );
    BeaconViewOperationalRoute.page = _labelPage(
      BeaconViewOperationalRoute.name,
      'request-operational',
    );
    PostViewRoute.page = PageInfo(
      PostViewRoute.name,
      builder: (data) => Column(
        children: [
          Text(
            'post:${data.inheritedPathParams.getString('id', '')}',
            textDirection: TextDirection.ltr,
          ),
          const Expanded(child: AutoRouter()),
        ],
      ),
    );
    GraphRoute.page = PageInfo(
      GraphRoute.name,
      builder: (data) => Text(
        'graph:${data.inheritedPathParams.getString('id', '')}',
        textDirection: TextDirection.ltr,
      ),
    );
    ForwardsGraphRoute.page = _labelPage(
      ForwardsGraphRoute.name,
      'forwards-graph',
    );
    InviteGenealogyRoute.page = _labelPage(
      InviteGenealogyRoute.name,
      'genealogy',
    );
    RatingRoute.page = _labelPage(RatingRoute.name, 'rating');
    InboxRejectedRoute.page = _labelPage(
      InboxRejectedRoute.name,
      'inbox-rejected',
    );
    AuthLoginRoute.page = _labelPage(AuthLoginRoute.name, 'auth-login');
    AcceptInviteRoute.page = PageInfo(
      AcceptInviteRoute.name,
      builder: (data) => Text(
        'invite:${data.inheritedPathParams.getString('id', '')}',
        textDirection: TextDirection.ltr,
      ),
    );
  });

  tearDownAll(() {
    HomeRoute.page = homePage;
    MyWorkRoute.page = workPage;
    ConversationsRoute.page = conversationsPage;
    InboxRoute.page = inboxPage;
    UpdatesRoute.page = updatesPage;
    FriendsRoute.page = friendsPage;
    BlockedUsersRoute.page = blockedPage;
    PersonForwardRoute.page = forwardPage;
    ConstellationRoute.page = constellationPage;
    ProfileRoute.page = mePage;
    ProfileViewRoute.page = profilePage;
    BeaconViewRoute.page = beaconViewPage;
    PostViewRoute.page = postViewPage;
    BeaconViewOperationalRoute.page = beaconViewOperationalPage;
    GraphRoute.page = graphPage;
    ForwardsGraphRoute.page = forwardsGraphPage;
    InviteGenealogyRoute.page = genealogyPage;
    RatingRoute.page = ratingPage;
    InboxRejectedRoute.page = rejectedPage;
    AuthLoginRoute.page = authPage;
    AcceptInviteRoute.page = invitePage;
  });

  setUp(() {
    requestsBuilds = 0;
    effects = null;
    postJoin = PostJoinNavigationCubit();
    UnknownHashRouteNotice.instance.resetForTest();
    addTearDown(UnknownHashRouteNotice.instance.resetForTest);
    router = RootRouter(
      Logger('RootBrowseRoutingTest'),
      _FakeAuthCubit(),
      _FakeSettingsCubit(),
      postJoin,
    )..fieldShellOverride = constellationTabShell.page;
  });

  tearDown(() => router.dispose());

  Future<void> pumpRouter(
    WidgetTester tester, {
    required String initialPath,
  }) async {
    tester.binding.platformDispatcher.defaultRouteNameTestValue = initialPath;
    addTearDown(
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
    );
    await tester.pumpWidget(
      MaterialApp.router(
        builder: (_, child) => effects == null
            ? child!
            : UiEffectHandler(effects: effects!, child: child!),
        routerConfig: router.config(
          deepLinkBuilder: router.deepLinkBuilder,
          deepLinkTransformer: router.deepLinkTransformer,
          reevaluateListenable: router.reevaluateListenable,
          includePrefixMatches: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void expectBranch(String path, String marker, HomeTab tab, int index) {
    final page = find.text(marker);
    expect(page, findsOneWidget);
    expect(router.currentUrl, path);
    final tabs = AutoTabsRouter.of(page.evaluate().single);
    expect(tabs.activeIndex, HomeTabSpec.forTab(tab).index);
    expect(tabs.activeIndex, index);
  }

  for (final path in ['/', '/home', kPathRecover]) {
    testWidgets(
      'signed-in entry at $path opens Field without building Requests',
      (
        tester,
      ) async {
        await pumpRouter(tester, initialPath: path);
        expect(requestsBuilds, 0);
        expectBranch(
          '/home/constellation',
          'constellation-root',
          HomeTab.constellation,
          2,
        );
      },
    );
  }

  for (final action in ['reset', 'Back fallback', 'home replacement effect']) {
    testWidgets(
      '$action without a destination returns from Requests to Field',
      (
        tester,
      ) async {
        await pumpRouter(tester, initialPath: '/home/work');
        expectBranch('/home/work', 'work-root', HomeTab.work, 1);
        switch (action) {
          case 'reset':
            await router.resetToHome();
          case 'Back fallback':
            expect(router.canPop(), isFalse);
            await router.popOrGoHome();
          case 'home replacement effect':
            GetIt.I.registerSingleton<AppNavigator>(router);
            addTearDown(() => GetIt.I.unregister<AppNavigator>());
            dispatchUiEffect(
              tester.element(find.text('work-root')),
              const NavigateReplace(NavigateReplaceTarget.home),
            );
        }
        await tester.pumpAndSettle();
        expectBranch(
          '/home/constellation',
          'constellation-root',
          HomeTab.constellation,
          2,
        );
      },
    );
  }

  testWidgets(
    'explicit Home resets choose Requests or Activity, while a bare reset chooses Field',
    (tester) async {
      await pumpRouter(tester, initialPath: kPathConversations);
      await router.resetToHome(tab: HomeTab.work);
      await tester.pumpAndSettle();
      expectBranch(kPathMyWork, 'work-root', HomeTab.work, 1);
      await router.resetToHome(tab: HomeTab.inbox);
      await tester.pumpAndSettle();
      expectBranch(kPathInbox, 'inbox-root', HomeTab.inbox, 3);
      await router.resetToHome();
      await tester.pumpAndSettle();
      expectBranch(
        kPathConstellation,
        'constellation-root',
        HomeTab.constellation,
        2,
      );
    },
  );

  for (final (prefix, detail, ownerPath, marker, tab, index) in const [
    (kPathBeaconView, 'request', kPathMyWork, 'work-root', HomeTab.work, 1),
    (
      kPathPostView,
      'post',
      kPathConversations,
      'conversations-root',
      HomeTab.conversations,
      0,
    ),
  ]) {
    testWidgets(
      'Back from a cold $detail keeps its owner distinct from bare Home',
      (tester) async {
        const id = 'Blinked000001';
        await pumpRouter(tester, initialPath: '$prefix/$id');
        expect(find.text('$detail:$id'), findsOneWidget);
        await router.maybePop();
        await tester.pumpAndSettle();
        expectBranch(ownerPath, marker, tab, index);
        await router.resetToHome();
        await tester.pumpAndSettle();
        expectBranch(
          kPathConstellation,
          'constellation-root',
          HomeTab.constellation,
          2,
        );
      },
    );
  }

  for (final surface in AttentionSurface.values) {
    testWidgets(
      'a ${surface.name} notice returns from its detail to its own destination, not default Home',
      (tester) async {
        final reselect = HomeTabReselectCubit();
        GetIt.I.registerSingleton<HomeTabReselectCubit>(reselect);
        addTearDown(() async {
          await GetIt.I.unregister<HomeTabReselectCubit>();
          await reselect.close();
        });
        await pumpRouter(tester, initialPath: kPathConversations);
        const id = 'Blinked000001';
        unawaited(
          router.openFromUpdate(
            AttentionReceipt(
              id: 'notice',
              category: '',
              kind: '',
              priority: '',
              title: '',
              body: '',
              actionUrl: '$kPathBeaconView/$id',
              createdAt: DateTime.utc(2026),
              collapsedCount: 0,
              presentationPayloadJson: '{}',
              surface: surface,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('request:$id'), findsOneWidget);
        await router.maybePop();
        await tester.pumpAndSettle();
        if (surface == AttentionSurface.myWork) {
          expectBranch(kPathMyWork, 'work-root', HomeTab.work, 1);
        } else {
          expectBranch(kPathInbox, 'inbox-root', HomeTab.inbox, 3);
        }
        await router.resetToHome();
        await tester.pumpAndSettle();
        expectBranch(
          kPathConstellation,
          'constellation-root',
          HomeTab.constellation,
          2,
        );
      },
    );
  }

  testWidgets('a valid recovery invite takes precedence over default Home', (
    tester,
  ) async {
    const code = 'I806d29daebbe';
    await pumpRouter(tester, initialPath: '$kPathRecover?invite=$code');
    expect(router.currentUrl, '$kPathAcceptInvite/$code');
    expect(find.text('invite:$code'), findsOneWidget);
    await router.resetToHome();
    await tester.pumpAndSettle();
    expectBranch(
      kPathConstellation,
      'constellation-root',
      HomeTab.constellation,
      2,
    );
  });

  for (final (isPost, detail, ownerPath, marker, tab, index) in const [
    (false, 'request', kPathInbox, 'inbox-root', HomeTab.inbox, 3),
    (
      true,
      'post',
      kPathConversations,
      'conversations-root',
      HomeTab.conversations,
      0,
    ),
  ]) {
    testWidgets(
      'a joined $detail opens over its destination instead of default Home',
      (tester) async {
        const id = 'Bjoined000001';
        final bus = effects = UiEffectBus();
        final screen = ScreenCubit.local(bus);
        GetIt.I
          ..registerSingleton<AppNavigator>(router)
          ..registerSingleton<PostJoinNavigationCubit>(postJoin)
          ..registerSingleton<PostJoinBeaconHandoffPort>(_NoLandingHandoff())
          ..registerSingleton<ScreenCubit>(screen);
        addTearDown(() async {
          await GetIt.I.unregister<ScreenCubit>();
          await GetIt.I.unregister<PostJoinBeaconHandoffPort>();
          await GetIt.I.unregister<PostJoinNavigationCubit>();
          await GetIt.I.unregister<AppNavigator>();
          await screen.close();
        });
        postJoin.set(
          PostJoinDestination(
            beaconId: id,
            isPost: isPost,
            showSnackbar: false,
          ),
        );
        await pumpRouter(tester, initialPath: kPathHome);
        expect(find.text('$detail:$id'), findsOneWidget);
        await router.maybePop();
        await tester.pumpAndSettle();
        expectBranch(ownerPath, marker, tab, index);
        await router.resetToHome();
        await tester.pumpAndSettle();
        expectBranch(
          kPathConstellation,
          'constellation-root',
          HomeTab.constellation,
          2,
        );
      },
    );
  }

  for (final (path, marker, tab, index) in const [
    ('/home/conversations', 'conversations-root', HomeTab.conversations, 0),
    ('/home/work', 'work-root', HomeTab.work, 1),
    ('/home/constellation', 'constellation-root', HomeTab.constellation, 2),
    ('/home/inbox', 'inbox-root', HomeTab.inbox, 3),
    ('/home/profile', 'me-root', HomeTab.me, 4),
  ]) {
    testWidgets(
      'Profile navigation: cold start at $path selects its branch in Home',
      (tester) async {
        await pumpRouter(tester, initialPath: path);
        expectBranch(path, marker, tab, index);
        expect(
          HomeTabSpec.destinationIndexFor(index),
          index,
        );
        expect(HomeTabSpec.destinations.map((spec) => spec.tab), [
          HomeTab.conversations,
          HomeTab.work,
          HomeTab.constellation,
          HomeTab.inbox,
          HomeTab.me,
        ]);
      },
    );
  }

  test('browse details have one canonical root registration', () {
    for (final name in [
      ProfileViewRoute.name,
      GraphRoute.name,
      ForwardsGraphRoute.name,
      InviteGenealogyRoute.name,
      RatingRoute.name,
      InboxRejectedRoute.name,
    ]) {
      expect(_countRoutePages(router.routes, name), 1, reason: name);
    }
  });

  testWidgets(
    'pushPath profile from constellation tab opens root ProfileView',
    (tester) async {
      await pumpRouter(tester, initialPath: kPathConstellation);
      expect(find.text('constellation-root'), findsOneWidget);

      final failures = <Object>[];
      unawaited(
        router.pushPath(
          '$kPathProfileView/U2',
          includePrefixMatches: true,
          onFailure: failures.add,
        ),
      );
      await tester.pumpAndSettle();

      expect(failures, isEmpty, reason: '$failures');
      expect(find.text('profile:U2'), findsOneWidget);
      expect(router.stackData.map((data) => data.name), [
        HomeRoute.name,
        ProfileViewRoute.name,
      ]);
    },
  );

  testWidgets('warm Home to root detail preserves active tab after Back', (
    tester,
  ) async {
    await pumpRouter(tester, initialPath: '/home/inbox');
    final tabs = router.innerRouterOf<TabsRouter>(HomeRoute.name)!;
    expect(tabs.activeIndex, HomeTabSpec.forTab(HomeTab.inbox).index);

    unawaited(router.push(ProfileViewRoute(id: 'U2')));
    await tester.pumpAndSettle();

    expect(router.stackData.map((data) => data.name), [
      HomeRoute.name,
      ProfileViewRoute.name,
    ]);
    expect(find.text('profile:U2'), findsOneWidget);
    expect(router.navigationHistory.urlState.url, '/profile/view/U2');

    await router.maybePop();
    await tester.pumpAndSettle();
    expect(tabs.activeIndex, HomeTabSpec.forTab(HomeTab.inbox).index);
    expect(find.text('inbox-root'), findsOneWidget);
  });

  Future<void> platformLink(WidgetTester tester, String path) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/navigation',
      const JSONMethodCodec().encodeMethodCall(
        MethodCall('pushRouteInformation', {'location': path}),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  const profile = '/home/profile';
  const people = '$profile/people';
  const blocked = '$people/blocked';
  void expectMe(String path, {bool checkUrl = true}) {
    final target = Uri.parse(path);
    final isPeople = target.path != profile;
    final isBlocked = target.path == blocked;
    expect(UnknownHashRouteNotice.instance.takePending(), isFalse);
    expect(find.byType(SnackBar), findsNothing);
    expect(router.stackData.map((r) => r.name), [HomeRoute.name]);
    final tabs = router.innerRouterOf<TabsRouter>(HomeRoute.name)!;
    expect(tabs.activeIndex, 4);
    expect(tabs.current.name, meTabShell.name);
    final branch = tabs.stackRouterOfIndex(4)!;
    expect(branch.stackData.map((r) => r.name), [
      ProfileRoute.name,
      if (isPeople) FriendsRoute.name,
      if (isBlocked) BlockedUsersRoute.name,
    ]);
    if (isPeople && !isBlocked) {
      final data = branch.stackData.last;
      final args = data.argsAs<FriendsRouteArgs>(
        orElse: () =>
            FriendsRouteArgs(initialTab: data.queryParams.optString('tab')),
      );
      expect(args.initialTab, target.queryParameters['tab']);
    }
    expect(
      find.text(
        isBlocked
            ? 'blocked'
            : isPeople
            ? 'network-root'
            : 'me-root',
      ),
      findsOneWidget,
    );
    if (checkUrl) {
      final actual = Uri.parse(router.currentUrl);
      expect(actual.path, target.path);
      expect(actual.queryParameters, target.queryParameters);
    }
  }

  Future<void> backToProfile(WidgetTester tester, String path) async {
    if (path == blocked) {
      await router.maybePopTop();
      await tester.pumpAndSettle();
      expectMe(people, checkUrl: false);
    }
    if (path != profile) {
      await router.maybePopTop();
      await tester.pumpAndSettle();
      expectMe(profile, checkUrl: false);
    }
  }

  const sources = ['/home/network', '/home/people', people];
  for (final (link, canonical) in [
    (profile, profile),
    for (final source in sources)
      for (final suffix in [
        '',
        '?tab=invitations',
        '?tab=people-without-accounts',
        '?tab=invitations&source=mail',
      ])
        ('$source$suffix', '$people$suffix'),
    ('/home/network/blocked', blocked),
    (blocked, blocked),
  ]) {
    for (final delivery in ['cold', 'hash', 'platform', 'notification']) {
      testWidgets(
        'Profile navigation: $delivery $link opens $canonical with one Home',
        (tester) async {
          switch (delivery) {
            case 'cold' || 'hash':
              await pumpRouter(
                tester,
                initialPath: delivery == 'hash' ? '/#$link' : link,
              );
            case 'platform' || 'notification':
              await pumpRouter(tester, initialPath: '/home/work');
              expect(find.text('work-root'), findsOneWidget);
              if (delivery == 'platform') {
                await platformLink(tester, link);
              } else {
                unawaited(router.openFromNotificationLink(link));
                await tester.pumpAndSettle();
              }
          }
          expectMe(canonical);
          expect(
            router.pathResolvesThroughWildcardFallback(Uri.parse(link).path),
            isFalse,
          );
          await backToProfile(tester, canonical);
        },
      );
    }
  }

  for (final source in [people, '$people?tab=invitations', blocked]) {
    for (final intent in [
      'my profile',
      'own link',
      'open me',
      'reset me',
      'open network',
      'reset network',
      'reset default',
    ]) {
      testWidgets(
        'Profile navigation: $intent from $source replaces the nested destination',
        (tester) async {
          await pumpRouter(tester, initialPath: source);
          expectMe(source);
          switch (intent) {
            case 'own link':
              await platformLink(tester, '/profile/view/U1');
            case 'my profile':
              unawaited(router.openMyProfile());
            case 'open me':
              unawaited(router.openHomeTab(HomeTab.me));
            case 'reset me':
              unawaited(router.resetToHome(tab: HomeTab.me));
            case 'open network':
              unawaited(router.openHomeTab(HomeTab.network));
            case 'reset network':
              unawaited(router.resetToHome(tab: HomeTab.network));
            case 'reset default':
              unawaited(router.resetToHome());
          }
          await tester.pumpAndSettle();
          if (intent == 'reset default') {
            expectBranch(
              '/home/constellation',
              'constellation-root',
              HomeTab.constellation,
              2,
            );
          } else {
            expectMe(intent.endsWith('network') ? people : profile);
          }
        },
      );
    }
  }

  for (final (link, marker, route) in [
    ('/profile/view/U2', 'profile:U2', ProfileViewRoute.name),
    ('/profile/view/U2?entry=people', 'profile:U2', ProfileViewRoute.name),
    ('/forward-person/U2', 'profile:U2', ProfileViewRoute.name),
    ('/graph/forwards/B1', 'forwards-graph', ForwardsGraphRoute.name),
    ('/rating', 'rating', RatingRoute.name),
    (kPathInviteGenealogy, 'genealogy', InviteGenealogyRoute.name),
  ]) {
    testWidgets(
      'Profile navigation: $link returns through People when cold and Activity when warm',
      (tester) async {
        await pumpRouter(tester, initialPath: link);
        for (final cold in [true, false]) {
          if (!cold) {
            await platformLink(tester, '/home/inbox');
            expect(find.text('inbox-root'), findsOneWidget);
            await platformLink(tester, link);
          }
          if (link.startsWith('/forward-person/')) {
            expect(find.text('forward'), findsOneWidget);
            await router.maybePop();
            await tester.pumpAndSettle();
          }
          expect(find.text(marker), findsOneWidget);
          expect(router.stackData.map((r) => r.name), [HomeRoute.name, route]);
          if (link.contains('entry=')) {
            expect(
              router.stackData.last.argsAs<ProfileViewRouteArgs>().entry,
              'people',
            );
          }
          await router.maybePop();
          await tester.pumpAndSettle();
          if (cold) {
            expectMe(people, checkUrl: false);
            await backToProfile(tester, people);
          } else {
            expectBranch('/home/inbox', 'inbox-root', HomeTab.inbox, 3);
          }
        }
      },
    );
  }

  testWidgets('unsupported /home/<tab>/<detail> URL falls back to Home', (
    tester,
  ) async {
    await pumpRouter(
      tester,
      initialPath: '/home/inbox/profile/view/U2',
    );

    final tabs = router.innerRouterOf<TabsRouter>(HomeRoute.name)!;
    expect(tabs.activeIndex, 2);
    expect(router.stackData.last.name, HomeRoute.name);
    expect(router.navigationHistory.urlState.url, '/home/constellation');
  });

  testWidgets('Profile to Graph to Profile pops in reverse order', (
    tester,
  ) async {
    await pumpRouter(tester, initialPath: '/profile/view/U2');
    unawaited(router.push(GraphRoute(focus: 'U2')));
    await tester.pumpAndSettle();
    unawaited(router.push(ProfileViewRoute(id: 'U3')));
    await tester.pumpAndSettle();

    expect(router.stackData.map((data) => data.name), [
      HomeRoute.name,
      ProfileViewRoute.name,
      GraphRoute.name,
      ProfileViewRoute.name,
    ]);
    expect(find.text('profile:U3'), findsOneWidget);

    await router.maybePop();
    await tester.pumpAndSettle();
    expect(find.text('graph:U2'), findsOneWidget);
    await router.maybePop();
    await tester.pumpAndSettle();
    expect(find.text('profile:U2'), findsOneWidget);
  });

  testWidgets('self profile keeps Home Me special handling', (tester) async {
    await pumpRouter(tester, initialPath: '/home/work');
    unawaited(router.push(ProfileViewRoute(id: 'U1')));
    await tester.pumpAndSettle();

    expect(router.stackData.map((data) => data.name), [HomeRoute.name]);
    final tabs = router.innerRouterOf<TabsRouter>(HomeRoute.name)!;
    expect(tabs.activeIndex, HomeTabSpec.forTab(HomeTab.me).index);
    expect(find.text('me-root'), findsOneWidget);
  });

  testWidgets('warm notification pushes above the current source', (
    tester,
  ) async {
    await pumpRouter(tester, initialPath: '/home/inbox');
    unawaited(router.openFromNotificationLink('/profile/view/U2'));
    await tester.pumpAndSettle();

    expect(router.stackData.map((data) => data.name), [
      HomeRoute.name,
      ProfileViewRoute.name,
    ]);
    await router.maybePop();
    await tester.pumpAndSettle();
    expect(find.text('inbox-root'), findsOneWidget);
  });

  testWidgets('post expiry warning push payload opens the Post it names', (
    tester,
  ) async {
    // The FCM `data` map the server builds for a postExpiringSoon outbox row
    // (`buildFcmMessagePayload`). The native tap handler and the web service
    // worker both navigate by `link` alone, so the warning reaches its Post
    // only if the payload's own `link` resolves to the Post named by its
    // `beaconId`.
    const pushData = <String, String>{
      'title': 'Your chat is about to expire',
      'body': 'Your chat expires in under 3 hours',
      'link': '/#$kPathBeaconView/Bpost000000001?is_deep_link=true',
      'kind': 'postExpiringSoon',
      'beaconId': 'Bpost000000001',
    };
    expect(pushData['kind'], 'postExpiringSoon');
    final postId = pushData['beaconId']!;
    final link = pushData['link']!;
    expect(
      Uri.parse(link.replaceFirst('/#', '')).path,
      '$kPathBeaconView/$postId',
      reason: 'the warning link must name the Post in beaconId',
    );

    await pumpRouter(tester, initialPath: '/home/inbox');
    unawaited(router.openFromNotificationLink(link));
    await tester.pumpAndSettle();

    expect(router.stackData.map((data) => data.name), [
      HomeRoute.name,
      BeaconViewRoute.name,
    ]);
    expect(find.text('request:$postId'), findsOneWidget);
  });

  testWidgets(
    'legacy /home/updates deep link lands on notification history',
    (tester) async {
      await pumpRouter(tester, initialPath: kPathUpdates);
      await tester.pumpAndSettle();

      expect(router.navigationHistory.urlState.url, kPathInboxHistory);
      expect(find.text('updates-root'), findsOneWidget);
    },
  );

  testWidgets('product alias /home/posts opens Conversations', (tester) async {
    await pumpRouter(tester, initialPath: kPathHomePostsAlias);
    expectBranch(
      kPathConversations,
      'conversations-root',
      HomeTab.conversations,
      0,
    );
  });

  testWidgets('product alias /home/activity opens Activity', (tester) async {
    await pumpRouter(tester, initialPath: kPathHomeActivityAlias);
    expectBranch(kPathInbox, 'inbox-root', HomeTab.inbox, 3);
  });

  testWidgets('Profile navigation: product alias /home/people opens People', (
    tester,
  ) async {
    await pumpRouter(tester, initialPath: kPathHomePeopleAlias);
    expect(router.navigationHistory.urlState.url, '/home/profile/people');
    expect(find.text('network-root'), findsOneWidget);
  });

  testWidgets('product alias /profile opens Me profile tab', (tester) async {
    await pumpRouter(tester, initialPath: kPathProfileTabAlias);
    expectBranch(kPathProfile, 'me-root', HomeTab.me, 4);
  });

  test('profile alias does not steal /profile/edit', () {
    expect(
      router.pathResolvesThroughWildcardFallback(kPathProfileEdit),
      isFalse,
    );
    expect(
      router.pathResolvesThroughWildcardFallback(kPathProfileTabAlias),
      isFalse,
    );
  });

  test('wildcard fallback detection matches unknown hash paths', () {
    expect(router.pathResolvesThroughWildcardFallback('/doesnotexist'), isTrue);
    expect(router.pathResolvesThroughWildcardFallback('/settings/zzz'), isTrue);
    expect(
      router.pathResolvesThroughWildcardFallback('$kPathBeaconView/fake'),
      isFalse,
    );
    expect(
      router.pathResolvesThroughWildcardFallback(kPathHomePostsAlias),
      isFalse,
    );
  });

  test('malformed Request detail paths schedule the unknown-link notice', () async {
    UnknownHashRouteNotice.instance.resetForTest();
    expect(
      router.pathResolvesThroughWildcardFallback('$kPathBeaconView/'),
      isTrue,
    );
    await router.deepLinkTransformer(Uri.parse('$kPathBeaconView/'));
    expect(UnknownHashRouteNotice.instance.takePending(), isTrue);
    UnknownHashRouteNotice.instance.resetForTest();
    expect(
      router.pathResolvesThroughWildcardFallback('$kPathPostView/'),
      isTrue,
    );
    await router.deepLinkTransformer(Uri.parse('$kPathPostView/'));
    expect(UnknownHashRouteNotice.instance.takePending(), isTrue);
  });

  test('unknown hash deep link schedules a one-time notice', () async {
    UnknownHashRouteNotice.instance.resetForTest();
    await router.deepLinkTransformer(Uri.parse('/doesnotexist'));
    expect(UnknownHashRouteNotice.instance.takePending(), isTrue);
    UnknownHashRouteNotice.instance.resetForTest();
    await router.deepLinkTransformer(Uri.parse(kPathHomePostsAlias));
    expect(UnknownHashRouteNotice.instance.takePending(), isFalse);
    UnknownHashRouteNotice.instance.resetForTest();
    await router.deepLinkTransformer(Uri(path: kPathHome));
    expect(UnknownHashRouteNotice.instance.takePending(), isFalse);
  });
}
