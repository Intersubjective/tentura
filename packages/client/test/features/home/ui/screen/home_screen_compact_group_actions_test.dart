@TestOn('vm')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:logging/logging.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_camera_controls.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_selection_layers.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/features/home/domain/entity/post_join_destination.dart';
import 'package:tentura/features/home/domain/port/home_orientation_preferences_port.dart';
import 'package:tentura/features/home/domain/port/post_join_beacon_handoff_port.dart';
import 'package:tentura/features/home/ui/bloc/home_activation_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_operational_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../../../support/constellation_composer_screen_harness.dart';
import '../../../../support/constellation_field_wire_fixture.dart';
import '../../../../support/constellation_store_fixture.dart';
import '../../../../support/fake_app_navigator.dart';
import '../../../../support/phone_surface.dart';
import '../../../../support/remote_wire_harness.dart';
import '../../../my_work/my_work_test_support.dart';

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

const _amy = 'Uamy000000001';
const _bob = 'Ubob000000001';
final _bar = find.byKey(const Key('constellation.selection.bar'));
final _clear = find.byKey(const Key('constellation.selection.clear'));
final _nav = find.byType(HomeBottomNavigationBar);
final _screen = find.byType(ConstellationScreen);
final _body = find.byType(ConstellationBody);
final _fieldIndex = HomeTabSpec.forTab(HomeTab.constellation).index;

typedef _Session = ({
  ConstellationStoreFixture store,
  ConstellationCubit field,
});

Future<_Session> _load(WidgetTester tester, String viewerId) async {
  late _Session result;
  final sent = <WireSent>[];
  await tester.runAsync(
    () => withRemoteWire(
      {
        'ConstellationFieldFetch': constellationFieldWire(
          now: DateTime.now().toUtc(),
          viewerId: viewerId,
          phantoms: const [],
          contacts: const {_amy: 'Анна', _bob: 'Борис'},
        ),
      },
      sent,
      (remote) async {
        final store = ConstellationStoreFixture(
          ConstellationRepository(remote),
          accountId: viewerId,
        );
        final field = store.createCubit(
          viewer: Profile(id: viewerId, displayName: 'Я'),
        );
        await store.ready();
        await field.load().timeout(const Duration(seconds: 15));
        result = (store: store, field: field);
      },
    ),
  );
  expect(sent.map((r) => r.operationName), contains('ConstellationFieldFetch'));
  expect(
    result.field.state.field!.peers.map((p) => p.id),
    containsAll([_amy, _bob]),
  );
  return result;
}

// Real Home and Field; only unrelated pages and the pushed detail are stubs.
class _HomeRouter extends RootStackRouter {
  _HomeRouter(this.session);
  final ValueNotifier<_Session> session;

  Widget _fieldPage() => ValueListenableBuilder(
    valueListenable: session,
    builder: (_, current, _) => MultiBlocProvider(
      key: ValueKey(current.field.viewerId),
      providers: [
        BlocProvider.value(value: current.field),
        BlocProvider(create: (_) => ConstellationSelectionCubit()),
        BlocProvider<GraphPersonContextCubit>(
          create: (_) => ComposerHarnessContextCubit(),
        ),
        BlocProvider.value(value: GetIt.I<HomeTabReselectCubit>()),
        BlocProvider.value(value: GetIt.I<ScreenCubit>()),
      ],
      child: const ConstellationScreen(),
    ),
  );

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
                  builder: (_) => spec.tab == HomeTab.constellation
                      ? _fieldPage()
                      : const Scaffold(),
                ),
              ),
              if (spec.tab == HomeTab.constellation)
                AutoRoute(
                  path: 'detail',
                  page: PageInfo(
                    'Detail',
                    builder: (_) => const Scaffold(body: Text('Detail')),
                  ),
                ),
            ],
          ),
      ],
    ),
  ];
}

Future<ValueNotifier<_Session>> _pump(
  WidgetTester tester, {
  double inset = 0,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = kPhoneSurface;
  addTearDown(tester.view.reset);
  final session = ValueNotifier(await _load(tester, 'Uviewer000001'));
  addTearDown(session.dispose);
  registerFakeAppNavigator();
  final attention = HomeAttentionCubit(
    buildStubAttentionCase(),
    _Accounts(),
    Logger('home-field-test'),
  );
  final postJoin = PostJoinNavigationCubit();
  final router = _HomeRouter(session);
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
    MaterialApp.router(
      theme: TenturaTheme.light(),
      locale: const Locale('ru'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          padding: EdgeInsets.only(bottom: inset),
          viewPadding: EdgeInsets.only(bottom: inset),
        ),
        child: TenturaResponsiveScope(child: child!),
      ),
      routerConfig: router.config(
        deepLinkBuilder: (_) => DeepLink([
          HomeRoute(
            children: [
              constellationTabShell(children: [const ConstellationRoute()]),
            ],
          ),
        ]),
      ),
    ),
  );
  await tester.pumpAndSettle();
  session.value.field.dismissFieldHoldHint();
  await tester.pumpAndSettle();
  expect(MediaQuery.sizeOf(tester.element(_body)), kPhoneSurface);
  _expectNav(tester, _fieldIndex);
  return session;
}

ConstellationSelectionCubit _selection(WidgetTester tester) =>
    tester.element(_body).read();

Future<void> _select(WidgetTester tester) async {
  _selection(tester).addAll([
    for (final id in [_amy, _bob]) ConstellationAnchorTarget.person(id),
  ]);
  await tester.pumpAndSettle();
  expect(_selection(tester).state.count, 2);
  expect(_bar, findsOneWidget);
}

void _expectNav(WidgetTester tester, int index) {
  expect(_nav, findsOneWidget);
  expect(
    tester.widget<HomeBottomNavigationBar>(_nav).selectedIndex,
    HomeTabSpec.destinationIndexFor(index),
  );
  for (final action in ['bar', 'clear', 'arrange']) {
    expect(
      find.byKey(Key('constellation.selection.$action'), skipOffstage: false),
      findsNothing,
    );
  }
}

void _expectSlot(WidgetTester tester) {
  expect(_nav, findsNothing);
  expect(_bar, findsOneWidget);
  final shell = tester.widget<HomeRailLayout>(find.byType(HomeRailLayout));
  expect(shell.bottomBar, isNotNull);
  expect(
    find.descendant(
      of: find.byWidget(shell.bottomBar!),
      matching: _bar,
      matchRoot: true,
    ),
    findsOneWidget,
  );
  expect(find.descendant(of: _screen, matching: _bar), findsNothing);
  expect(
    tester.getBottomLeft(_body).dy,
    lessThanOrEqualTo(tester.getTopLeft(_bar).dy),
  );
  final l10n = L10n.of(tester.element(_body))!;
  expect(
    tester
        .widget<Text>(find.byKey(const Key('constellation.selection.count')))
        .data,
    l10n.constellationSelectionCount(2),
  );
}

void main() {
  testWidgets(
    'two selected people move group actions below the Field in place of navigation',
    (tester) async {
      await _pump(tester);
      final selection = _selection(tester)..setSelecting(true);
      await tester.pumpAndSettle();
      expect(
        _nav,
        findsOneWidget,
        reason: 'the empty select tool is not a group',
      );
      selection.setSelecting(false);
      await _select(tester);
      _expectSlot(tester);
    },
  );

  testWidgets(
    'only a normal group replaces navigation, not Choose, composing or Arrange',
    (tester) async {
      final session = await _pump(tester);
      await _select(tester);
      final selection = _selection(tester);
      final navWhileSelected = _nav.evaluate().length;
      final choice = selection.beginChoose(
        {ConstellationAnchorTarget.person(_amy)},
      );
      await tester.pumpAndSettle();
      expect(selection.state.choosing, isTrue);
      _expectNav(tester, _fieldIndex);
      selection.escape();
      expect(await choice, isNull);
      await tester.pumpAndSettle();
      expect(_bar, findsOneWidget);
      session.value.field.enterComposing(
        draftCentre: const Offset(120, 120),
        candidateIds: const {_amy, _bob},
        selectedIds: const {_amy},
        onToggle: (_) {},
      );
      await tester.pumpAndSettle();
      expect(session.value.field.state.isComposing, isTrue);
      _expectNav(tester, _fieldIndex);
      session.value.field.exitComposing();
      selection
        ..enterArranging()
        ..addAll([
          ConstellationAnchorTarget.person(_amy),
          ConstellationAnchorTarget.person(_bob),
        ]);
      await tester.pumpAndSettle();
      expect(_nav, findsOneWidget);
      expect(_bar, findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('constellation.arranging.toolbar')),
          matching: _clear,
        ),
        findsOneWidget,
      );
      expect(
        navWhileSelected,
        0,
        reason: 'navigation must be absent before leaving the selected group',
      );
    },
  );

  testWidgets(
    'sector editing and cancellation keep the group in the Home slot',
    (tester) async {
      await _pump(tester);
      await _select(tester);
      _expectSlot(tester);
      await tester.tap(
        find.byKey(const Key('constellation.selection.arrange')),
      );
      await tester.pumpAndSettle();
      final cancel = find.byKey(
        const Key('constellation.selection.sector_cancel'),
      );
      expect(find.descendant(of: _bar, matching: cancel), findsOneWidget);
      expect(_selection(tester).state.sector, isNotNull);
      final navWhileEditing = _nav.evaluate().length;
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(_selection(tester).state.sector, isNull);
      expect(navWhileEditing, 0);
      _expectSlot(tester);
    },
  );

  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.escape]) {
    testWidgets(
      '${key.keyLabel} dismisses the group slot and returns focus to the Field',
      (tester) async {
        await _pump(tester);
        await _select(tester);
        final navWhileSelected = _nav.evaluate().length;
        final icon = find.descendant(
          of: _clear,
          matching: find.byIcon(Icons.deselect),
        );
        final focus = Focus.of(tester.element(icon))..requestFocus();
        await tester.pumpAndSettle();
        expect(focus.hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        _expectNav(tester, _fieldIndex);
        expect(_selection(tester).state.isEmpty, isTrue);
        final node = FocusManager.instance.primaryFocus;
        expect(node?.context?.mounted, isTrue);
        expect(
          node!.context!.findAncestorWidgetOfExactType<ConstellationScreen>(),
          isNotNull,
        );
        expect(
          navWhileSelected,
          0,
          reason: 'Clear must replace, not cover, navigation',
        );
      },
    );
  }

  testWidgets(
    'changing Home tabs replaces all Field actions with the new destination',
    (tester) async {
      await _pump(tester);
      await _select(tester);
      final navWhileSelected = _nav.evaluate().length;
      final network = HomeTabSpec.forTab(HomeTab.network).index;
      tester.element(_body).tabsRouter.setActiveIndex(network);
      await tester.pumpAndSettle();
      _expectNav(tester, network);
      expect(
        navWhileSelected,
        0,
        reason: 'navigation must be absent before leaving the selected group',
      );
    },
  );

  testWidgets(
    'a Field detail hides both bottom modes and popping restores navigation for an empty Field',
    (tester) async {
      await _pump(tester);
      await _select(tester);
      final selection = _selection(tester);
      final branch = tester.element(_body).router;
      final navWhileSelected = _nav.evaluate().length;
      unawaited(branch.push<void>(const PageRouteInfo<void>('Detail')));
      await tester.pumpAndSettle();
      expect(branch.stackData, hasLength(2));
      expect(find.text('Detail'), findsOneWidget);
      expect(_nav, findsNothing);
      expect(_bar, findsNothing);
      selection.clear();
      branch.pop();
      await tester.pumpAndSettle();
      _expectNav(tester, _fieldIndex);
      expect(
        navWhileSelected,
        0,
        reason: 'navigation must be absent before leaving the selected group',
      );
    },
  );

  testWidgets(
    'sign-out drops selected people before another account loads its Field',
    (tester) async {
      final session = await _pump(tester);
      final next = await _load(tester, 'Uviewer000002');
      await _select(tester);
      final arrange = tester
          .widget<FilledButton>(
            find.byKey(const Key('constellation.selection.arrange')),
          )
          .onPressed!;
      final navWhileSelected = _nav.evaluate().length;
      final previous = _selection(tester);
      final old = session.value;
      await tester.runAsync(() async {
        old.store.account.add('');
        await old.store.ready();
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(old.field.state.field, isNull);
      final emptyAtSignOut = previous.state.isEmpty;
      _expectNav(tester, _fieldIndex);
      session.value = next;
      await tester.pumpAndSettle();
      expect(
        tester.element(_body).read<ConstellationCubit>().viewerId,
        next.field.viewerId,
      );
      expect(_selection(tester).state.isEmpty, isTrue);
      _expectNav(tester, _fieldIndex);
      final newSelection = _selection(tester).state;
      final newField = next.field.state;
      expect(arrange, returnsNormally);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_selection(tester).state, newSelection);
      expect(next.field.state, newField);
      expect(
        emptyAtSignOut,
        isTrue,
        reason: 'the selection must not outlive its viewer',
      );
      expect(
        navWhileSelected,
        0,
        reason: 'navigation must be absent before leaving the selected group',
      );
    },
  );

  testWidgets(
    'a resize moves the same group between the compact slot and the wide map',
    (tester) async {
      await _pump(tester);
      await _select(tester);
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<NavigationRail>(find.byType(NavigationRail))
            .selectedIndex,
        _fieldIndex,
      );
      expect(_nav, findsNothing);
      expect(_bar, findsOneWidget);
      expect(find.descendant(of: _body, matching: _bar), findsOneWidget);
      expect(_selection(tester).state.count, 2);
      tester.view.physicalSize = kPhoneSurface;
      await tester.pumpAndSettle();
      expect(find.byType(NavigationRail), findsNothing);
      _expectSlot(tester);
    },
  );

  testWidgets(
    'a hidden Field cannot clear its group through a retained Home action',
    (tester) async {
      final session = await _pump(tester);
      await _select(tester);
      final selection = _selection(tester);
      final clear = tester.widget<IconButton>(_clear).onPressed!;
      tester
          .element(_body)
          .tabsRouter
          .setActiveIndex(HomeTabSpec.forTab(HomeTab.network).index);
      await tester.pumpAndSettle();
      final before = selection.state;
      final fieldBefore = session.value.field.state;
      expect(clear, returnsNormally);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(selection.state, before);
      expect(session.value.field.state, fieldBefore);
    },
  );

  testWidgets(
    'Clear retained from a dismissed group cannot clear a later selection',
    (tester) async {
      final session = await _pump(tester);
      await _select(tester);
      final clear = tester.widget<IconButton>(_clear).onPressed!;
      await tester.tap(_clear);
      await tester.pumpAndSettle();
      _expectNav(tester, _fieldIndex);
      final selection = _selection(tester)
        ..toggle(ConstellationAnchorTarget.person(_amy));
      await tester.pumpAndSettle();
      final before = selection.state;
      final field = session.value.field;
      final fieldBefore = field.state;
      expect(before.count, 1);
      expect(clear, returnsNormally);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(field.state, fieldBefore);
      expect(selection.state, before);
      expect(_bar, findsOneWidget);
    },
  );

  testWidgets(
    'only group actions are announced and hit at the compact bottom edge',
    (tester) async {
      await _pump(tester);
      // Requests and Posts also label Field filters. Only Home destinations
      // announce their tab position alongside the name.
      final count = tester
          .widget<HomeBottomNavigationBar>(_nav)
          .destinations
          .length;
      final material = MaterialLocalizations.of(tester.element(_nav));
      final positions = {
        for (var index = 1; index <= count; index++)
          material.tabLabel(tabIndex: index, tabCount: count),
      };
      final destinations = find.semantics.byPredicate(
        (node) =>
            node.getSemanticsData().flagsCollection.isButton &&
            positions.contains(node.label.split('\n').last),
      );
      expect(destinations, findsNWidgets(count));
      final l10n = L10n.of(tester.element(_body))!;
      await _select(tester);
      expect(
        find.byType(ConstellationSelectionBar, skipOffstage: false),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ConstellationSelectionBar>(
              find.byType(ConstellationSelectionBar),
            )
            .arrangingEmbedded,
        isFalse,
      );
      for (final label in [
        l10n.constellationGather,
        l10n.constellationTidyUp,
        l10n.constellationArrangeSector,
        l10n.constellationSelectionClear,
      ]) {
        expect(find.semantics.byLabel(label), findsOneWidget);
      }
      final center = tester.getCenter(_bar);
      final path = tester.hitTestOnBinding(center).path.map((e) => e.target);
      expect(path, contains(tester.renderObject(_bar)));
      expect(
        find.byType(ConstellationSelectionBar).hitTestable(),
        findsOneWidget,
      );
      expect(_nav.hitTestable(), findsNothing);
      expect(_nav, findsNothing);
      expect(find.semantics.byLabel(l10n.homeNavLandmark), findsNothing);
      expect(destinations, findsNothing);
    },
  );

  testWidgets(
    'navigation and group actions each reserve the phone inset once below the graph',
    (tester) async {
      const inset = 34.0;
      await _pump(tester, inset: inset);
      final navRow = find
          .descendant(of: _nav, matching: find.byType(Row))
          .first;
      final bottom = kPhoneSurface.height - inset;
      expect(tester.getBottomLeft(navRow).dy, closeTo(bottom, 0.5));
      expect(
        tester.getBottomLeft(_body).dy,
        closeTo(tester.getTopLeft(navRow).dy, 0.5),
      );
      double cameraBottom() => tester
          .widget<ConstellationCameraControls>(
            find.byType(ConstellationCameraControls),
          )
          .viewportInsets
          .bottom;
      final restingChrome = cameraBottom();
      await _select(tester);
      expect(tester.getBottomLeft(_bar).dy, closeTo(bottom, 0.5));
      final expectedEdge = bottom - tester.getSize(_bar).height;
      expect(tester.getBottomLeft(_body).dy, closeTo(expectedEdge, 0.5));
      final graph = find.descendant(
        of: _body,
        matching: find.byType(GraphView<NodeDetails, EdgeDetails>),
      );
      expect(tester.getBottomLeft(graph).dy, closeTo(expectedEdge, 0.5));
      expect(
        cameraBottom(),
        closeTo(restingChrome, 0.5),
        reason: 'the slot is already outside the graph viewport',
      );
    },
  );

  testWidgets(
    'tapping two people loaded from GraphQL replaces navigation until Clear',
    (tester) async {
      await _pump(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      try {
        for (final id in [_amy, _bob]) {
          await tester.tap(find.byKey(TestIds.key(TestIds.graphNode(id))));
          await tester.pumpAndSettle();
        }
      } finally {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      }
      expect(_selection(tester).state.count, 2);
      _expectSlot(tester);
      await tester.tap(_clear);
      await tester.pumpAndSettle();
      _expectNav(tester, _fieldIndex);
    },
  );
}
