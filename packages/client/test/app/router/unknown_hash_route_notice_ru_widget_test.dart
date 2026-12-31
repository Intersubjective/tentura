import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/app/router/unknown_hash_route_notice.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../support/phone_surface.dart';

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

class _NoticeHarness extends StatelessWidget {
  const _NoticeHarness();

  @override
  Widget build(BuildContext context) {
    return AutoTabsRouter(
      routes: [for (final spec in HomeTabSpec.all) spec.shell()],
      duration: Duration.zero,
      transitionBuilder: (_, child, _) => child,
      builder: (context, child) {
        return Scaffold(
          body: UnknownHashRouteNoticeListener(
            tabsRouter: context.tabsRouter,
            child: child,
          ),
        );
      },
    );
  }
}

PageInfo _labelPage(String name, String label) => PageInfo(
  name,
  builder: (_) => Text(label, textDirection: TextDirection.ltr),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late RootRouter router;
  late PageInfo homePage;
  late PageInfo workPage;
  late PageInfo conversationsPage;
  late PageInfo inboxPage;
  late PageInfo constellationPage;
  late PageInfo friendsPage;
  late PageInfo profilePage;
  late PageInfo authLoginPage;

  // Teardown callbacks run in reverse registration order. Check that the
  // original Conversations builder is available to the next bundled suite.
  tearDownAll(() {
    expect(ConversationsRoute.page, same(conversationsPage));
  });

  setUpAll(() {
    homePage = HomeRoute.page;
    workPage = MyWorkRoute.page;
    // The page builders are process-wide statics, and test files bundled into
    // one isolate share them: restore every one this file overrides.
    conversationsPage = ConversationsRoute.page;
    inboxPage = InboxRoute.page;
    constellationPage = ConstellationRoute.page;
    friendsPage = FriendsRoute.page;
    profilePage = ProfileRoute.page;
    authLoginPage = AuthLoginRoute.page;

    HomeRoute.page = PageInfo(
      HomeRoute.name,
      builder: (_) => const _NoticeHarness(),
    );
    MyWorkRoute.page = _labelPage(MyWorkRoute.name, 'work-root');
    for (final spec in HomeTabSpec.all) {
      if (spec.tab == HomeTab.work) continue;
      final name = spec.rootRoute().routeName;
      final page = PageInfo(
        name,
        builder: (_) => Text('$name-root', textDirection: TextDirection.ltr),
      );
      switch (spec.tab) {
        case HomeTab.conversations:
          ConversationsRoute.page = page;
        case HomeTab.inbox:
        case HomeTab.updates:
          InboxRoute.page = page;
        case HomeTab.constellation:
          ConstellationRoute.page = page;
        case HomeTab.network:
          FriendsRoute.page = page;
        case HomeTab.me:
          ProfileRoute.page = page;
        case HomeTab.work:
          break;
      }
    }
    AuthLoginRoute.page = _labelPage(AuthLoginRoute.name, 'auth-login');
  });

  tearDownAll(() {
    HomeRoute.page = homePage;
    MyWorkRoute.page = workPage;
    ConversationsRoute.page = conversationsPage;
    InboxRoute.page = inboxPage;
    ConstellationRoute.page = constellationPage;
    FriendsRoute.page = friendsPage;
    ProfileRoute.page = profilePage;
    AuthLoginRoute.page = authLoginPage;
  });

  setUp(() {
    UnknownHashRouteNotice.instance.resetForTest();
    router = RootRouter(
      Logger('UnknownHashNoticeRuTest'),
      _FakeAuthCubit(),
      _FakeSettingsCubit(),
      PostJoinNavigationCubit(),
    )..fieldShellOverride = constellationTabShell.page;
  });

  tearDown(() => router.dispose());

  Future<void> pumpUnknownHashRoute(WidgetTester tester) async {
    await usePhoneSurface(tester);
    tester.binding.platformDispatcher.defaultRouteNameTestValue =
        '/doesnotexist';
    addTearDown(
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
    );
    await tester.pumpWidget(
      MaterialApp.router(
        locale: const Locale('ru'),
        scaffoldMessengerKey: snackbarKey,
        localizationsDelegates: const [
          ...L10n.localizationsDelegates,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: L10n.supportedLocales,
        routerConfig: router.config(
          deepLinkBuilder: router.deepLinkBuilder,
          deepLinkTransformer: router.deepLinkTransformer,
          reevaluateListenable: router.reevaluateListenable,
          includePrefixMatches: false,
          navigatorObservers: () => [ClearSnackBarsOnPushObserver()],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows one RU notice on Field for each wildcard fallback', (
    tester,
  ) async {
    await pumpUnknownHashRoute(tester);

    final messageText = find.descendant(
      of: find.byType(SnackBar),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text.toPlainText() == 'Эта ссылка недоступна',
      ),
    );
    for (final nextPath in [null, '/settings/zzz']) {
      if (nextPath != null) {
        unawaited(router.openPath(nextPath));
        await tester.pumpAndSettle();
      }
      expect(router.currentUrl, '/home/constellation');
      expect(router.innerRouterOf<TabsRouter>(HomeRoute.name)!.activeIndex, 2);
      expect(UnknownHashRouteNotice.instance.hasPending, isFalse);
      expect(messageText, findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);

      final box = tester.getRect(messageText);
      expect(box.width, lessThanOrEqualTo(kPhoneSurface.width));
      expect(box.bottom, lessThanOrEqualTo(kPhoneSurface.height));

      snackbarKey.currentState!.hideCurrentSnackBar();
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    }
  });
}
