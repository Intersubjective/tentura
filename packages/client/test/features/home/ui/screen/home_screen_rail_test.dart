import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/home/domain/port/home_orientation_preferences_port.dart';
import 'package:tentura/features/home/ui/bloc/home_activation_cubit.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_operational_cubit.dart';
import 'package:tentura/features/home/domain/entity/post_join_destination.dart';
import 'package:tentura/features/home/domain/port/post_join_beacon_handoff_port.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_rail_account_footer.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../../support/fake_app_navigator.dart';
import '../../../my_work/my_work_test_support.dart';
import '../rail_expectations.dart';

class _Accounts implements AttentionAccountPort {
  @override
  Stream<String> get currentAccountChanges => const Stream.empty();
}

class _SignedOutAuth extends Fake implements AuthCubit {
  @override
  AuthState get state => AuthState(updatedAt: DateTime.utc(2026));

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _OrientationPreferences extends Fake
    implements HomeOrientationPreferencesPort {}

class _NoInviteHandoff implements PostJoinBeaconHandoffPort {
  @override
  PostJoinDestination? readAndClear() => null;
}

class _MyWork extends Mock implements MyWorkCubit {
  @override
  MyWorkState get state => const MyWorkState();

  @override
  Stream<MyWorkState> get stream => const Stream.empty();
}

const _mePage = Key('me-page');

/// Retain the real shell and Requests top bar while isolating unrelated tabs
/// and supplying the loading Requests state in place of account-scoped DI.
class _HomeRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
    AutoRoute(
      path: '/',
      page: HomeRoute.page,
      children: [
        for (final spec in HomeTabSpec.all)
          AutoRoute(
            path: spec.tab.name,
            page: spec.shell.page,
            initial: spec.tab == HomeTab.work,
            children: [
              AutoRoute(
                path: '',
                initial: true,
                page: PageInfo(
                  spec.rootRoute().routeName,
                  builder: (_) => switch (spec.tab) {
                    HomeTab.work => const MyWorkScreen(),
                    HomeTab.me => const Scaffold(body: SizedBox(key: _mePage)),
                    _ => const Scaffold(),
                  },
                ),
              ),
            ],
          ),
      ],
    ),
  ];
}

Future<void> _pump(
  WidgetTester tester, {
  Size size = expandedWindow,
  ThemeData? theme,
  Locale locale = const Locale('en'),
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final attention = HomeAttentionCubit(
    buildStubAttentionCase(),
    _Accounts(),
    Logger('home-rail-test'),
  );
  final postJoin = PostJoinNavigationCubit();
  final router = _HomeRouter();
  final screen = ScreenCubit.local();
  final activation = HomeActivationCubit(_OrientationPreferences());
  final inbox = InboxOperationalCubit();
  final reselect = HomeTabReselectCubit();
  GetIt.I
    ..registerSingleton<AuthCubit>(_SignedOutAuth())
    ..registerSingleton<ScreenCubit>(screen, dispose: (cubit) => cubit.close())
    ..registerSingleton<HomeTabReselectCubit>(
      reselect,
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<InboxOperationalCubit>(
      inbox,
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<HomeActivationCubit>(
      activation,
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<HomeAttentionCubit>(
      attention,
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<PostJoinNavigationCubit>(postJoin)
    ..registerSingleton<PostJoinBeaconHandoffPort>(_NoInviteHandoff());
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
    await GetIt.I.reset();
  });
  await tester.pumpWidget(
    BlocProvider<MyWorkCubit>.value(
      value: _MyWork(),
      child: MaterialApp.router(
        theme: theme ?? TenturaTheme.light(),
        locale: locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (_, child) => TenturaResponsiveScope(child: child!),
        routerConfig: router.config(
          deepLinkBuilder: (_) => DeepLink([
            HomeRoute(
              children: [
                workTabShell(children: [const MyWorkRoute()]),
              ],
            ),
          ]),
        ),
      ),
    ),
  );
  // Let the route and chrome mount without settling the Requests loading UI.
  for (var frame = 0; frame < 12; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  for (final (size, extended) in [
    (regularWindow, false),
    (expandedWindow, true),
  ]) {
    testWidgets('home shows all rail labels at ${size.width.toInt()} pixels', (
      tester,
    ) async {
      await _pump(tester, size: size);
      expectRailWidth(tester, extended: extended);
    });

    testWidgets(
      'home has a styled New request FAB at ${size.width.toInt()} pixels',
      (tester) async {
        registerFakeAppNavigator();
        await _pump(tester, size: size);
        expectRailFab(tester);
      },
    );
  }

  testWidgets('home emphasizes the selected Requests destination', (
    tester,
  ) async {
    await _pump(tester, size: regularWindow);
    expectRailSelection(tester);
  });

  testWidgets(
    'expanded Requests opens the composer from its only New request action',
    (tester) async {
      final navigator = registerFakeAppNavigator();
      await _pump(tester);
      final create = find.bySemanticsLabel('New request');
      final topBar = find.byType(TenturaTopBar);
      expect(topBar, findsOneWidget);
      final topBarControls = find.descendant(
        of: topBar,
        matching: find.byType(TenturaTopBarControl),
      );
      final l10n = L10n.of(tester.element(topBar))!;
      expect(
        tester
            .widgetList<TenturaTopBarControl>(topBarControls)
            .map(
              (control) => control.tooltip,
            ),
        unorderedEquals([
          l10n.myWorkFilterMenuTooltip,
          l10n.myWorkSortMenuTooltip,
        ]),
      );
      final tapTargets = find.byWidgetPredicate(
        (widget) => switch (widget) {
          GestureDetector() => widget.onTap != null,
          InkResponse() => widget.onTap != null,
          Semantics() => widget.properties.onTap != null,
          _ => false,
        },
        description: 'enabled tap target',
      );
      final filterAndSortTargets = find
          .descendant(
            of: topBarControls,
            matching: tapTargets,
          )
          .evaluate()
          .toSet();
      expect(
        find.descendant(of: topBar, matching: tapTargets).evaluate(),
        everyElement(isIn(filterAndSortTargets)),
        reason: 'the Requests top bar has only filter and sort actions',
      );
      expect(create, findsOneWidget);
      expect(inRail(create), findsOneWidget);
      await tester.tap(create);
      await tester.pump();
      expect(navigator.intents, [const NavIntent('createBeacon')]);
    },
  );

  for (final (mode, theme) in [
    ('light', TenturaTheme.light()),
    ('dark', TenturaTheme.dark()),
  ]) {
    for (final size in [regularWindow, expandedWindow]) {
      testWidgets(
        '$mode home panes and rail share the frame color at ${size.width.toInt()} pixels',
        (tester) async {
          await _pump(tester, size: size, theme: theme);
          expectRailAndPaneFrame(tester);
        },
      );
    }
  }

  testWidgets(
    'short Russian home can scroll to every rail control and open Me',
    (tester) async {
      await _pump(tester, size: shortWindow, locale: const Locale('ru'));
      await revealShortRailControls(tester);
      await tester.tap(find.byKey(HomeRailAccountFooter.footerKey));
      await tester.pump();
      expect(tester.widget<NavigationRail>(rail).selectedIndex, isNull);
      // The selected tab mounts its nested route on the following frame.
      await tester.pump();
      expect(find.byKey(_mePage), findsOneWidget);
    },
  );
}
