import 'dart:ui' show Tristate;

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
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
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
import '../rail_account_status_expectations.dart';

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
const _phone = Size(375, 667);
const _english = ['Posts', 'Requests', 'Field', 'Activity', 'Profile'];

/// Retain the real shell and Requests top bar while isolating unrelated tabs
/// and supplying the loading Requests state in place of account-scoped DI.
class _HomeRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
    AutoRoute(
      path: '/home',
      page: HomeRoute.page,
      children: [
        for (final spec in HomeTabSpec.all)
          AutoRoute(
            path: spec.path.split('/').last,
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
                    _ => Scaffold(body: SizedBox(key: ValueKey(spec.tab))),
                  },
                ),
              ),
              AutoRoute(
                path: 'more',
                page: PageInfo(
                  'More${spec.tab.name}Route',
                  builder: (_) => const Scaffold(body: Text('more')),
                ),
              ),
              if (spec.tab == HomeTab.me) ...[
                AutoRoute(
                  path: 'people',
                  page: PageInfo(
                    FriendsRoute.name,
                    builder: (_) => const Scaffold(body: Text('friends')),
                  ),
                ),
                AutoRoute(
                  path: 'people/blocked',
                  page: PageInfo(
                    BlockedUsersRoute.name,
                    builder: (_) => const Scaffold(body: Text('blocked')),
                  ),
                ),
              ],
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
  HomeTab? initialTab,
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
          child: GetIt.I.isRegistered<ProfileCubit>() || desk != null
              ? BlocProvider<ProfileCubit>.value(
                  value: GetIt.I.isRegistered<ProfileCubit>()
                      ? GetIt.I<ProfileCubit>()
                      : _RequestsAuthor(),
                  child: child,
                )
              : child!,
        ),
        routerConfig: router.config(
          deepLinkBuilder: (_) => DeepLink.path(
            HomeTabSpec.forTab(initialTab ?? HomeTab.work).path,
          ),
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
  for (final size in [regularWindow, expandedWindow, shortWindow]) {
    testWidgets(
      'the rail keeps pausing controls and one Profile entry at $size',
      (tester) async {
        final navigator = registerFakeAppNavigator();
        final viewer = RailStatusProfile(availabilityTodayUtc());
        GetIt.I.registerSingleton<ProfileCubit>(viewer);
        addTearDown(() async {
          if (GetIt.I.isRegistered<ProfileCubit>()) {
            await GetIt.I.unregister<ProfileCubit>();
          }
          await viewer.close();
        });
        await _pump(tester, size: size);
        await exerciseRailPausedStatus(tester, viewer, size, navigator);
      },
    );
  }

  for (final target in ['People', 'Invitations', 'Blocked users']) {
    testWidgets(
      'Profile navigation: switching preserves $target and reselect resets only Profile',
      (tester) async {
        await _pump(tester);
        final tabs = AutoTabsRouter.of(tester.element(rail));
        Future<void> choose(String label) async {
          final button = railLabel(label);
          expect(button.hitTestable(), findsOneWidget);
          await tester.tap(button);
          await tester.pumpAndSettle();
        }

        List<String> stack(int index) => tabs
            .stackRouterOfIndex(index)!
            .stackData
            .map((r) => r.name)
            .toList();
        final others = <List<String>>[];
        for (final (index, label) in _english.take(4).indexed) {
          await choose(label);
          final branch = tabs.stackRouterOfIndex(index)!;
          await branch.navigate(
            PageRouteInfo<void>('More${HomeTabSpec.all[index].tab.name}Route'),
          );
          await tester.pumpAndSettle();
          expect(stack(index), hasLength(2));
          others.add(stack(index));
        }
        await choose('Profile');
        final me = tabs.stackRouterOfIndex(4)!;
        await me.navigate(
          FriendsRoute(
            initialTab: target == 'Invitations' ? 'invitations' : null,
          ),
        );
        if (target == 'Blocked users') {
          await me.navigate(const BlockedUsersRoute());
        }
        await tester.pumpAndSettle();
        final nested = [
          ProfileRoute.name,
          FriendsRoute.name,
          if (target == 'Blocked users') BlockedUsersRoute.name,
        ];
        expect(stack(4), nested);
        await choose('Requests');
        expect(tabs.activeIndex, 1);
        await choose('Profile');
        expect(stack(4), nested);
        expect(tester.widget<NavigationRail>(rail).selectedIndex, 4);
        expectRailAvatar(tester, selected: true);
        expect(List.generate(4, stack), others);
        await choose('Profile');
        expect(stack(4), [ProfileRoute.name]);
        expect(find.byKey(_mePage), findsOneWidget);
        expect(List.generate(4, stack), others);
      },
    );
  }

  for (final size in [regularWindow, expandedWindow]) {
    testWidgets(
      'Profile navigation: Russian large-text Home rail shows only the Field disk at ${size.width.toInt()} pixels',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _pump(tester, size: size, locale: const Locale('ru'));
        Object readDisk() {
          expect(tester.takeException(), isNull);
          expectRailWidth(tester, extended: size == expandedWindow);
          const labels = ['Посты', 'Запросы', 'Поле', 'Активность', 'Профиль'];
          final widget = tester.widget<NavigationRail>(rail);
          expect(
            widget.destinations.map((d) => (d.label as Text).data),
            labels,
          );
          for (final label in labels) {
            expectLabelInWindow(tester, railLabel(label), size);
          }
          expectRailAvatar(tester, selected: false);
          return expectOnlyFieldRailDisk(tester);
        }

        final before = readDisk();
        await tester.tap(inRail(find.text('Поле')));
        await tester.pumpAndSettle();
        expect(tester.widget<NavigationRail>(rail).selectedIndex, 2);
        expect(readDisk(), isNot(before));
      },
    );
  }

  for (final (name, size, selector) in [
    ('bottom bar', _phone, find.byType(HomeBottomNavigationBar)),
    ('rail', regularWindow, rail),
  ]) {
    testWidgets(
      'Field is the third accessible tab, not a create action, in the $name',
      (tester) async {
        final navigator = registerFakeAppNavigator();
        await _pump(tester, size: size);
        Finder label(String text) => selector == rail
            ? railLabel(text)
            : find.descendant(of: selector, matching: find.text(text));
        final field = label('Field');
        final glyph = find.descendant(
          of: selector,
          matching: find.byIcon(TenturaIcons.graph),
        );
        final names = <List<String>>[];
        final diskCounts = <int>[];
        void readTabs(String open) {
          final announcements = <String>[];
          for (final title in _english) {
            final data = tester.getSemantics(label(title)).getSemanticsData();
            announcements.add(data.label);
            expect(data.flagsCollection.isButton, isTrue);
            expect(data.hasAction(SemanticsAction.tap), isTrue);
            expect(
              data.flagsCollection.isSelected == Tristate.isTrue,
              title == open,
            );
          }
          expect(glyph, findsOneWidget);
          // The rail has a separate create FAB; no add icon belongs to Field.
          final tile = find
              .ancestor(of: field, matching: find.bySubtype<InkResponse>())
              .first;
          expect(
            find.descendant(of: tile, matching: find.byIcon(Icons.add)),
            findsNothing,
          );
          names.add(announcements);
          diskCounts.add(circularGlyphDecoration(glyph).evaluate().length);
        }

        readTabs('Requests');
        await tester.tap(field);
        await tester.pumpAndSettle();
        expect(
          AutoTabsRouter.of(tester.element(selector)).root.currentUrl,
          '/home/constellation',
        );
        expect(
          find.byKey(const ValueKey(HomeTab.constellation)),
          findsOneWidget,
        );
        expect(navigator.intents, isEmpty);
        expect(find.byType(BottomSheet), findsNothing);
        readTabs('Field');
        final expected = [
          for (final (i, title) in _english.indexed)
            '$title\nTab ${i + 1} of 5',
        ];
        expect(names, [expected, expected]);
        expect(diskCounts, [1, 1]);
      },
    );
  }

  testWidgets(
    'Profile navigation: compact cold start selects the fifth destination',
    (tester) async {
      await _pump(tester, size: _phone, initialTab: HomeTab.me);
      final bar = find.byType(HomeBottomNavigationBar);
      expect(find.byKey(_mePage), findsOneWidget);
      expect(
        AutoTabsRouter.of(tester.element(bar)).root.currentUrl,
        '/home/profile',
      );
      final nav = tester.widget<HomeBottomNavigationBar>(bar);
      expect(nav.selectedIndex, 4);
      expect(nav.destinations.map((d) => d.label), _english);
    },
  );

  group('Requests rail composer accessibility', () {
    for (final (language, name) in [
      ('en', 'Create'),
      ('ru', 'Создать'),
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

    testWidgets('activating Create and choosing Request opens one composer', (
      tester,
    ) async {
      final navigator = registerFakeAppNavigator();
      await _pump(tester);

      final button = tester.getSemantics(railFab);
      final name = button.getSemanticsData().label;
      expect(navigator.intents, isEmpty);
      button.owner!.performAction(button.id, SemanticsAction.tap);
      await tester.pumpAndSettle();
      expect(name, 'Create');
      expect(navigator.intents, isEmpty);
      await tester.tap(find.text('Request'));
      await tester.pumpAndSettle();
      expect(navigator.intents, [const NavIntent('createBeacon')]);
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
      'home has a styled create FAB at ${size.width.toInt()} pixels',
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
      '$size Requests keeps its direct add only below desktop width',
      (tester) async {
        final navigator = registerFakeAppNavigator();
        await _pump(tester, size: size);
        final topBar = find.byType(TenturaTopBar);
        expectRailFab(tester);
        if (size == expandedWindow) {
          expect(topBar, findsNothing);
          expect(railCreate('Create').hitTestable(), findsOneWidget);
          return;
        }
        expect(topBar, findsOneWidget);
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
    'Profile navigation: rail destinations open their own URLs without starting creation',
    (tester) async {
      final navigator = registerFakeAppNavigator();
      await _pump(tester);
      final l10n = L10n.of(tester.element(rail))!;
      final positions = <int?>[];
      for (final (label, tab, path) in const [
        ('Posts', HomeTab.conversations, '/home/conversations'),
        ('Requests', HomeTab.work, '/home/work'),
        ('Field', HomeTab.constellation, '/home/constellation'),
        ('Activity', HomeTab.inbox, '/home/inbox'),
        ('Profile', HomeTab.me, '/home/profile'),
      ]) {
        final destination = railLabel(label);
        expect(destination.hitTestable(), findsOneWidget);
        await tester.tap(destination);
        await tester.pumpAndSettle();
        final tabs = AutoTabsRouter.of(tester.element(rail));
        expect(tabs.root.currentUrl, path);
        expect(
          tab == HomeTab.work
              ? find.byType(MyWorkScreen)
              : find.byKey(tab == HomeTab.me ? _mePage : ValueKey(tab)),
          findsOneWidget,
        );
        positions.add(tester.widget<NavigationRail>(rail).selectedIndex);
        expectRailFab(tester);
        expect(
          find.byTooltip(l10n.buttonCreate),
          findsOneWidget,
        );
        expect(
          inRail(find.bySemanticsLabel(l10n.buttonCreate)),
          findsOneWidget,
        );
        expect(navigator.intents, isEmpty);
        expect(find.byType(BottomSheet), findsNothing);
      }
      expectRailAvatar(tester, selected: true);
      expect(find.byTooltip(l10n.buttonCreate), findsOneWidget);
      expect(find.bySemanticsLabel(l10n.buttonCreate), findsOneWidget);
      expectRailFab(tester);
      expect(positions, [0, 1, 2, 3, 4]);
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
    'short Russian home can scroll to every rail control and open Profile',
    (tester) async {
      await _pump(tester, size: shortWindow, locale: const Locale('ru'));
      await revealShortRailControls(tester);
      await tester.tap(railLabel('Профиль'));
      await tester.pump();
      expect(tester.widget<NavigationRail>(rail).selectedIndex, 4);
      // The selected tab mounts its nested route on the following frame.
      await tester.pump();
      expect(find.byKey(_mePage), findsOneWidget);

      // Return to Requests after opening Profile with the rail scrolled.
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
