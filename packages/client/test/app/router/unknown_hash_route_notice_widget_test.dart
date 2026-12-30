import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/app/router/browse_deep_link.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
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
      Logger('UnknownHashNoticeWidgetTest'),
      _FakeAuthCubit(),
      _FakeSettingsCubit(),
      PostJoinNavigationCubit(),
    )..fieldShellOverride = constellationTabShell.page;
  });

  tearDown(() => router.dispose());

  Future<void> pumpWithInitialPath(
    WidgetTester tester, {
    required String initialPath,
    required Locale locale,
  }) async {
    tester.binding.platformDispatcher.defaultRouteNameTestValue = initialPath;
    addTearDown(
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
    );
    await tester.pumpWidget(
      MaterialApp.router(
        locale: locale,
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

  Finder snackBarText(String text) => find.descendant(
    of: find.byType(SnackBar),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is RichText && widget.text.toPlainText().contains(text),
    ),
  );

  for (final (prefix, isPost) in [
    (kPathBeaconView, false),
    (kPathPostView, true),
  ]) {
    test(
      'Valid ${isPost ? 'Post' : 'Request'} links retain their typed route after hash normalization',
      () async {
        const id = 'Blinked000001';
        final path = '$prefix/$id?tab=people';
        final canonical = Uri.parse(path);
        final expectedType = isPost
            ? isA<PostViewRoute>()
            : isA<BeaconViewRoute>();
        expect(await router.deepLinkTransformer(canonical), canonical);
        final normal = await router.deepLinkTransformer(Uri.parse('/#$path'));
        expect(normal.path, canonical.path);
        expect(normal.queryParameters, canonical.queryParameters);
        final route = buildBrowseDeepLinkStack(normal)?.detail;
        expect(route, expectedType);
        expect(route?.rawPathParams['id'], id);
        expect(UnknownHashRouteNotice.instance.hasPending, isFalse);
      },
    );
  }

  void expectField() {
    expect(router.currentUrl, '/home/constellation');
    expect(router.innerRouterOf<TabsRouter>(HomeRoute.name)!.activeIndex, 2);
    expect(find.text('${ConstellationRoute.name}-root'), findsOneWidget);
  }

  for (final coldStart in [true, false]) {
    testWidgets(
      'An unknown hash opens Field with one notice on ${coldStart ? 'cold launch' : 'in-app navigation'}',
      (tester) async {
        const hash = '/#/no-such-destination';
        final notice = snackBarText("This link isn't available");
        await pumpWithInitialPath(
          tester,
          initialPath: coldStart ? hash : '/home/work',
          locale: const Locale('en'),
        );
        if (!coldStart) {
          expect(notice, findsNothing);
          unawaited(router.openPath(hash));
          await tester.pumpAndSettle();
        }
        expectField();
        expect(notice, findsOneWidget);
        expect(find.byType(SnackBar), findsOneWidget);

        // Dismiss the visible bar so a duplicate queued by the second stage
        // of route parsing would become visible.
        snackbarKey.currentState!.hideCurrentSnackBar();
        await tester.pumpAndSettle();
        expect(notice, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final path in ['/doesnotexist', '/settings/zzz']) {
    testWidgets('cold start at $path opens Field with one EN notice', (
      tester,
    ) async {
      await pumpWithInitialPath(
        tester,
        initialPath: path,
        locale: const Locale('en'),
      );
      expectField();
      expect(UnknownHashRouteNotice.instance.hasPending, isFalse);
      expect(snackBarText("This link isn't available"), findsOneWidget);

      snackbarKey.currentState!.hideCurrentSnackBar();
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      unawaited(router.openPath('/another-unknown'));
      await tester.pumpAndSettle();
      expectField();
      expect(UnknownHashRouteNotice.instance.hasPending, isFalse);
      expect(snackBarText("This link isn't available"), findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
      snackbarKey.currentState!.hideCurrentSnackBar();
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    });
  }

  for (final (label, path) in [
    ('empty Request link', '/#/beacon/view/'),
    ('unknown hash link', '/#/nonexistent/route'),
  ]) {
    for (final (locale, compact) in [
      ('en', false),
      ('ru', false),
      ('ru', true),
    ]) {
      testWidgets(
        'A cold $label shows one Field notice ($locale, ${compact ? 'phone' : 'desktop'})',
        (tester) async {
          if (compact) {
            await usePhoneSurface(tester);
          } else {
            tester.view
              ..devicePixelRatio = 1
              ..physicalSize = const Size(1440, 900);
            addTearDown(tester.view.reset);
          }
          tester.platformDispatcher.textScaleFactorTestValue = 1;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await pumpWithInitialPath(
            tester,
            initialPath: path,
            locale: Locale(locale),
          );
          expectField();
          expect(find.byType(SnackBar), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(SnackBar),
              matching: find.text(
                locale == 'ru'
                    ? 'Эта ссылка недоступна'
                    : "This link isn't available",
                findRichText: true,
              ),
            ),
            findsOneWidget,
          );
          snackbarKey.currentState!.hideCurrentSnackBar();
          await tester.pumpAndSettle();
          expect(find.byType(SnackBar), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('cold start on unknown path shows RU snackbar on phone', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    await pumpWithInitialPath(
      tester,
      initialPath: '/doesnotexist',
      locale: const Locale('ru'),
    );
    expectField();
    final messageText = snackBarText('Эта ссылка недоступна');
    expect(messageText, findsOneWidget);
    final box = tester.getRect(messageText);
    expect(box.width, lessThanOrEqualTo(kPhoneSurface.width));
    expect(box.bottom, lessThanOrEqualTo(kPhoneSurface.height));
  });

  testWidgets('in-app navigation shows one notice per unknown path', (
    tester,
  ) async {
    await pumpWithInitialPath(
      tester,
      initialPath: '/home/work',
      locale: const Locale('en'),
    );
    expect(snackBarText("This link isn't available"), findsNothing);

    unawaited(router.pushPath('/settings/zzz'));
    await tester.pumpAndSettle();
    expectField();
    expect(snackBarText("This link isn't available"), findsOneWidget);

    snackbarKey.currentState!.hideCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);

    unawaited(router.pushPath('/another-unknown'));
    await tester.pumpAndSettle();
    expect(UnknownHashRouteNotice.instance.hasPending, isFalse);
    expect(snackBarText("This link isn't available"), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
    snackbarKey.currentState!.hideCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets(
    'scheduling while Field is active shows the notice without navigating',
    (tester) async {
      await pumpWithInitialPath(
        tester,
        initialPath: '/home/constellation',
        locale: const Locale('en'),
      );

      UnknownHashRouteNotice.instance.schedule();
      await tester.pumpAndSettle();

      expectField();
      expect(snackBarText("This link isn't available"), findsOneWidget);
    },
  );
  testWidgets('a notice waits on Requests until Field becomes active', (
    tester,
  ) async {
    await pumpWithInitialPath(
      tester,
      initialPath: '/home/work',
      locale: const Locale('en'),
    );
    UnknownHashRouteNotice.instance.schedule();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    router
        .innerRouterOf<TabsRouter>(HomeRoute.name)!
        .setActiveIndex(
          HomeTabSpec.forTab(HomeTab.constellation).index,
        );
    await tester.pumpAndSettle();
    expectField();
    expect(snackBarText("This link isn't available"), findsOneWidget);
    snackbarKey.currentState!.hideCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });
}
