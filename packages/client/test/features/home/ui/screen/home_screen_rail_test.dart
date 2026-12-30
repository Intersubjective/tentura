import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/home/domain/port/home_orientation_preferences_port.dart';
import 'package:tentura/features/home/ui/bloc/home_activation_cubit.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_operational_cubit.dart';
import 'package:tentura/features/home/domain/entity/post_join_destination.dart';
import 'package:tentura/features/home/domain/port/post_join_beacon_handoff_port.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_rail_account_footer.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../../support/fake_app_navigator.dart';
import '../../../../support/phone_surface.dart';
import '../../../../support/remote_wire_harness.dart';
import '../../../my_work/my_work_offer_wire_support.dart';
import '../../../my_work/my_work_test_support.dart';
import '../../../my_work/requests_title_test_support.dart'
    show requestsTestViewerId;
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

class _RequestsAuthor extends Fake implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(profile: offerDeskAuthor);

  @override
  Stream<ProfileState> get stream => const Stream.empty();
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
  MyWorkCubit? desk,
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
  if (desk != null) {
    GetIt.I.registerSingleton<ClosureRepository>(FakeMyWorkClosureRepository());
  }
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
    await GetIt.I.reset();
  });
  await tester.pumpWidget(
    BlocProvider<MyWorkCubit>.value(
      value: desk ?? _MyWork(),
      child: MaterialApp.router(
        theme: theme ?? TenturaTheme.light(),
        locale: locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (_, child) => TenturaResponsiveScope(
          child: desk == null
              ? child!
              : BlocProvider<ProfileCubit>.value(
                  value: _RequestsAuthor(),
                  child: child!,
                ),
        ),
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
  // Let the route and chrome mount even when Requests is still loading.
  for (var frame = 0; frame < 12; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Iterable<SemanticsNode> _semanticsSubtree(SemanticsNode root) sync* {
  if (root.isMergedIntoParent) return;
  yield root;
  final children = <SemanticsNode>[];
  root.visitChildren((child) {
    children.add(child);
    return true;
  });
  for (final child in children) {
    yield* _semanticsSubtree(child);
  }
}

void main() {
  group('Requests rail composer accessibility', () {
    for (final (language, name) in [
      ('en', 'New request'),
      ('ru', 'Новый запрос'),
    ]) {
      testWidgets('the rail exposes one focusable create button named $name', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final attention = buildStubAttentionCase();
        addTearDown(attention.dispose);
        final server = DeskOfferWireServer();
        final sent = <WireSent>[];
        await tester.runAsync(
          () => withRemoteWire({}, sent, (remote) async {
            final desk = MyWorkCubit(
              userId: requestsTestViewerId,
              myWorkCase: buildTestMyWorkCase(
                repo: MyWorkRepository(remote),
                attentionCase: attention,
              ),
            );
            try {
              final state = await desk.stream
                  .firstWhere((state) => state.firstLoadDone || state.hasError)
                  .timeout(const Duration(seconds: 8));
              expect(state.loadError, isNull);
              expect(
                sent.map((entry) => entry.operationName),
                contains('MyWorkInit'),
              );
              // Check compact Russian Home on the same loaded Requests route
              // before widening it to exercise the desktop-only control.
              if (language == 'ru') await usePhoneSurface(tester);
              await _pump(
                tester,
                size: language == 'ru' ? kPhoneSurface : expandedWindow,
                locale: Locale(language),
                desk: desk,
              );
              if (language == 'ru') {
                expect(
                  find.text(lookupL10n(const Locale('ru')).myWork),
                  findsWidgets,
                );
                expect(
                  tester.takeException(),
                  isNull,
                  reason: '375×667 Russian Home',
                );
                expect(rail, findsNothing);
                await tester.binding.setSurfaceSize(null);
                tester.view.physicalSize = expandedWindow;
                await tester.pumpAndSettle();
              }

              expect(find.text(offerDeskTitle), findsOneWidget);
              final button = tester.getSemantics(railFab);
              final railTree = tester.getSemantics(rail);
              expect(
                _semanticsSubtree(
                  railTree,
                ).where((node) => node.getSemanticsData().label == name),
                [button],
                reason:
                    'Only the button itself should carry the rail create name',
              );
              expect(
                button,
                isSemantics(
                  label: name,
                  tooltip: '',
                  isButton: true,
                  isFocusable: true,
                  hasTapAction: true,
                ),
              );
            } finally {
              await tester.pumpWidget(const SizedBox.shrink());
              await desk.close();
            }
          }, responseFor: server.respond),
        );
      });
    }

    testWidgets('activating the named create button opens one composer', (
      tester,
    ) async {
      final navigator = registerFakeAppNavigator();
      await _pump(tester);

      final button = tester.getSemantics(railFab);
      final name = button.getSemanticsData().label;
      expect(navigator.intents, isEmpty);
      button.owner!.performAction(button.id, SemanticsAction.tap);
      await tester.pump();
      expect(navigator.intents, [const NavIntent('createBeacon')]);
      expect(name, 'New request');
    });
  });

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

  for (final size in [regularWindow, expandedWindow]) {
    testWidgets(
      '$size Requests has its own add action alongside the working rail FAB',
      (tester) async {
        final navigator = registerFakeAppNavigator();
        await _pump(tester, size: size);
        final topBar = find.byType(TenturaTopBar);
        expect(topBar, findsOneWidget);
        expectRailFab(tester);
        final addInRail = railCreate('New request');
        expect(addInRail.hitTestable(), findsOneWidget);
        await tester.tap(addInRail);
        await tester.pump();
        expect(navigator.intents, [const NavIntent('createBeacon')]);
        final addInBar = find.descendant(
          of: topBar,
          matching: find.byTooltip('New request'),
        );
        expect(addInBar, findsOneWidget);
        expect(find.byTooltip('New request'), findsNWidgets(2));
        expect(addInBar.hitTestable(), findsOneWidget);
        expect(find.byType(FloatingActionButton), findsOneWidget);
      },
    );
  }

  testWidgets(
    'switching Home destinations keeps one global create action in the rail',
    (tester) async {
      await _pump(tester);
      final l10n = L10n.of(tester.element(rail))!;
      for (final (index, label) in railLabels(l10n).indexed.skip(1)) {
        final destination = inRail(find.text(label));
        expect(destination.hitTestable(), findsOneWidget);
        await tester.tap(destination);
        await tester.pumpAndSettle();
        expect(tester.widget<NavigationRail>(rail).selectedIndex, index);
        expect(railFab, findsOneWidget);
        expect(find.byTooltip(l10n.newBeacon), findsOneWidget);
        expect(find.bySemanticsLabel(l10n.newBeacon), findsOneWidget);
        expectRailFab(tester);
        expect(find.byType(MyWorkScreen), findsNothing);
      }
      await tester.tap(find.byKey(HomeRailAccountFooter.footerKey));
      await tester.pumpAndSettle();
      expect(find.byKey(_mePage), findsOneWidget);
      expect(find.byTooltip(l10n.newBeacon), findsOneWidget);
      expect(find.bySemanticsLabel(l10n.newBeacon), findsOneWidget);
      expectRailFab(tester);
    },
  );

  testWidgets(
    'compact Home leaves creation to Requests and adds no shell FAB',
    (tester) async {
      await _pump(tester, size: const Size(390, 800));
      expect(find.byType(MyWorkScreen), findsOneWidget);
      expect(rail, findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byTooltip('New request').hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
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

      // Return to Requests after testing the footer with the rail scrolled.
      final requests = inRail(find.text('Запросы'));
      await tester.ensureVisible(requests);
      await tester.pump();
      await tester.tap(requests.hitTestable());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(MyWorkScreen), findsOneWidget);
      final add = find.descendant(
        of: find.byType(TenturaTopBar),
        matching: find.byTooltip('Новый запрос'),
      );
      expect(add, findsOneWidget);
      expect(add.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
