import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/app/router/unknown_hash_route_notice.dart';
import 'package:tentura/consts.dart';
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

class _TestHomeShell extends StatelessWidget {
  const _TestHomeShell();

  @override
  Widget build(BuildContext context) => AutoTabsRouter(
    routes: [for (final spec in HomeTabSpec.all) spec.shell()],
    duration: Duration.zero,
    transitionBuilder: (_, child, _) => child,
    builder: (_, child) => child,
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
  late PageInfo homePage;
  late PageInfo workPage;
  late PageInfo conversationsPage;
  late PageInfo inboxPage;
  late PageInfo updatesPage;
  late PageInfo friendsPage;
  late PageInfo constellationPage;
  late PageInfo mePage;
  late PageInfo profilePage;
  late PageInfo beaconViewPage;
  late PageInfo beaconViewOperationalPage;
  late PageInfo graphPage;
  late PageInfo forwardsGraphPage;
  late PageInfo genealogyPage;
  late PageInfo ratingPage;
  late PageInfo rejectedPage;
  late PageInfo authPage;

  setUpAll(() {
    homePage = HomeRoute.page;
    workPage = MyWorkRoute.page;
    conversationsPage = ConversationsRoute.page;
    inboxPage = InboxRoute.page;
    updatesPage = UpdatesRoute.page;
    friendsPage = FriendsRoute.page;
    constellationPage = ConstellationRoute.page;
    mePage = ProfileRoute.page;
    profilePage = ProfileViewRoute.page;
    beaconViewPage = BeaconViewRoute.page;
    beaconViewOperationalPage = BeaconViewOperationalRoute.page;
    graphPage = GraphRoute.page;
    forwardsGraphPage = ForwardsGraphRoute.page;
    genealogyPage = InviteGenealogyRoute.page;
    ratingPage = RatingRoute.page;
    rejectedPage = InboxRejectedRoute.page;
    authPage = AuthLoginRoute.page;

    HomeRoute.page = PageInfo(
      HomeRoute.name,
      builder: (_) => const _TestHomeShell(),
    );
    MyWorkRoute.page = _labelPage(MyWorkRoute.name, 'work-root');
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
  });

  tearDownAll(() {
    HomeRoute.page = homePage;
    MyWorkRoute.page = workPage;
    ConversationsRoute.page = conversationsPage;
    InboxRoute.page = inboxPage;
    UpdatesRoute.page = updatesPage;
    FriendsRoute.page = friendsPage;
    ConstellationRoute.page = constellationPage;
    ProfileRoute.page = mePage;
    ProfileViewRoute.page = profilePage;
    BeaconViewRoute.page = beaconViewPage;
    BeaconViewOperationalRoute.page = beaconViewOperationalPage;
    GraphRoute.page = graphPage;
    ForwardsGraphRoute.page = forwardsGraphPage;
    InviteGenealogyRoute.page = genealogyPage;
    RatingRoute.page = ratingPage;
    InboxRejectedRoute.page = rejectedPage;
    AuthLoginRoute.page = authPage;
  });

  setUp(() {
    router = RootRouter(
      Logger('RootBrowseRoutingTest'),
      _FakeAuthCubit(),
      _FakeSettingsCubit(),
      PostJoinNavigationCubit(),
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

  for (final path in ['/', '/home']) {
    testWidgets('signed-in start at $path opens Requests in second position', (
      tester,
    ) async {
      await pumpRouter(tester, initialPath: path);
      expectBranch('/home/work', 'work-root', HomeTab.work, 1);
    });
  }

  testWidgets('resetToHome without a tab returns from Field to Requests', (
    tester,
  ) async {
    await pumpRouter(tester, initialPath: '/home/constellation');
    expect(find.text('constellation-root'), findsOneWidget);
    await router.resetToHome();
    await tester.pumpAndSettle();
    expectBranch('/home/work', 'work-root', HomeTab.work, 1);
  });

  for (final (path, marker, tab, index) in const [
    ('/home/conversations', 'conversations-root', HomeTab.conversations, 0),
    ('/home/work', 'work-root', HomeTab.work, 1),
    ('/home/constellation', 'constellation-root', HomeTab.constellation, 2),
    ('/home/inbox', 'inbox-root', HomeTab.inbox, 3),
    ('/home/network', 'network-root', HomeTab.network, 4),
    ('/home/profile', 'me-root', HomeTab.me, 5),
  ]) {
    testWidgets(
      'cold start at $path selects its branch in the reordered Home',
      (tester) async {
        await pumpRouter(tester, initialPath: path);
        expectBranch(path, marker, tab, index);
        expect(
          HomeTabSpec.destinationIndexFor(index),
          tab == HomeTab.me ? null : index,
        );
        expect(HomeTabSpec.destinations.map((spec) => spec.tab), [
          HomeTab.conversations,
          HomeTab.work,
          HomeTab.constellation,
          HomeTab.inbox,
          HomeTab.network,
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

  testWidgets('cold canonical Profile uses Network as semantic source', (
    tester,
  ) async {
    await pumpRouter(tester, initialPath: '/profile/view/U2');

    expect(router.stackData.map((data) => data.name), [
      HomeRoute.name,
      ProfileViewRoute.name,
    ]);
    final tabs = router.innerRouterOf<TabsRouter>(HomeRoute.name)!;
    expect(tabs.activeIndex, HomeTabSpec.forTab(HomeTab.network).index);
    expect(router.navigationHistory.urlState.url, '/profile/view/U2');
  });

  testWidgets('unsupported /home/<tab>/<detail> URL falls back to Home', (
    tester,
  ) async {
    await pumpRouter(
      tester,
      initialPath: '/home/inbox/profile/view/U2',
    );

    final tabs = router.innerRouterOf<TabsRouter>(HomeRoute.name)!;
    expect(tabs.activeIndex, HomeTabSpec.forTab(HomeTab.work).index);
    expect(router.stackData.last.name, HomeRoute.name);
    expect(router.navigationHistory.urlState.url, '/home/work');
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
      'title': 'Your post is about to expire',
      'body': 'Your post expires in under 3 hours',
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
    expect(router.navigationHistory.urlState.url, kPathConversations);
    expect(find.text('conversations-root'), findsOneWidget);
  });

  testWidgets('product alias /home/activity opens Activity', (tester) async {
    await pumpRouter(tester, initialPath: kPathHomeActivityAlias);
    expect(router.navigationHistory.urlState.url, kPathInbox);
    expect(find.text('inbox-root'), findsOneWidget);
  });

  testWidgets('product alias /home/people opens People', (tester) async {
    await pumpRouter(tester, initialPath: kPathHomePeopleAlias);
    expect(router.navigationHistory.urlState.url, kPathNetwork);
    expect(find.text('network-root'), findsOneWidget);
  });

  testWidgets('product alias /profile opens Me profile tab', (tester) async {
    await pumpRouter(tester, initialPath: kPathProfileTabAlias);
    expect(router.navigationHistory.urlState.url, kPathProfile);
    expect(find.text('me-root'), findsOneWidget);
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
