import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  setUpAll(() {
    // Bundled tests share the generated route classes and their page builders.
    homePage = HomeRoute.page;
    workPage = MyWorkRoute.page;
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
      Logger('WarmUnknownLinkTest'),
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

  Future<void> dispatch(
    WidgetTester tester,
    String method,
    Object? arguments,
  ) async {
    final data = const JSONMethodCodec().encodeMethodCall(
      MethodCall(method, arguments),
    );
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.navigation.name,
      data,
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  Future<void> pushRouteInformation(WidgetTester tester, String location) =>
      dispatch(tester, 'pushRouteInformation', <String, dynamic>{
        'location': location,
        'state': null,
      });

  void expectOnField(WidgetTester tester) {
    expect(tester.takeException(), isNull);
    expect(router.currentUrl, '/home/constellation');
    expect(router.innerRouterOf<TabsRouter>(HomeRoute.name)!.activeIndex, 2);
    expect(find.text('${ConstellationRoute.name}-root'), findsOneWidget);
  }

  for (final path in [
    '/doesnotexist',
    '/settings/zzz',
    '/#/no-such-destination',
  ]) {
    testWidgets(
      'warm unknown platform link $path lands on Field with one notice',
      (tester) async {
        await pumpWithInitialPath(
          tester,
          initialPath: '/home/work',
          locale: const Locale('en'),
        );
        expect(router.currentUrl, '/home/work');
        await pushRouteInformation(tester, path);
        expectOnField(tester);
        expect(snackBarText("This link isn't available"), findsOneWidget);
        expect(find.byType(SnackBar), findsOneWidget);
        snackbarKey.currentState!.hideCurrentSnackBar();
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);
      },
    );
  }

  testWidgets('legacy pushRoute with unknown path lands on Field', (
    tester,
  ) async {
    await pumpWithInitialPath(
      tester,
      initialPath: '/home/work',
      locale: const Locale('en'),
    );
    await dispatch(tester, 'pushRoute', '/doesnotexist');
    expectOnField(tester);
  });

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
        'A warm $label from Requests shows one Field notice ($locale, ${compact ? 'phone' : 'desktop'})',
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
            initialPath: '/home/work',
            locale: Locale(locale),
          );
          expect(router.currentUrl, '/home/work');
          expect(find.byType(SnackBar), findsNothing);
          await pushRouteInformation(tester, path);
          expectOnField(tester);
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

  for (final (language, compact) in [('en', false), ('ru', true)]) {
    testWidgets(
      'Each bad link in one session shows one fresh notice on Field ($language)',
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
          initialPath: '/home/work',
          locale: Locale(language),
        );
        expect(router.currentUrl, '/home/work');
        expect(find.byType(SnackBar), findsNothing);
        for (final path in [
          '/#/nonexistent/route',
          '/#/beacon/view/',
          '/#/nonexistent/route',
        ]) {
          await pushRouteInformation(tester, path);
          expectOnField(tester);
          expect(
            find.byType(SnackBar),
            findsOneWidget,
            reason: 'Opening $path',
          );
          expect(
            find.descendant(
              of: find.byType(SnackBar),
              matching: find.text(
                compact ? 'Эта ссылка недоступна' : "This link isn't available",
                findRichText: true,
              ),
            ),
            findsOneWidget,
          );
          // Hide, rather than clear, so a second queued notice becomes visible.
          snackbarKey.currentState!.hideCurrentSnackBar();
          await tester.pumpAndSettle();
          expect(
            find.byType(SnackBar),
            findsNothing,
            reason: 'No duplicate for $path',
          );
          expect(tester.takeException(), isNull);
        }
      },
    );
  }
}
