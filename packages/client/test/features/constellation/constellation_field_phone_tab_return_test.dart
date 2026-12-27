// Leaving the Field on a phone must not reflow the map. Home shows the
// assistant offer on every tab except the Field, so the kept-alive Field is
// laid out shorter while the viewer is away; that hidden resize must not
// move nodes or the camera (#1637).
@TestOn('vm')
library;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura/app/router/home_tab_branches.dart';
import 'package:tentura/app/router/root_router.gr.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_tag_lens_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_viewport_overlay.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/constellation_store_fixture.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'fixtures/constellation_reference_fixture.dart'
    show FieldBodyTestGraphPersonContextCubit;
import 'fixtures/field_caption_screen.dart';
import 'fixtures/field_caption_zoom.dart';
import 'fixtures/imported_tag_field.dart';

/// Height of Home's assistant offer on a phone. The Field hides that offer,
/// so leaving the tab gives the kept-alive map this much less height.
const _offerHeight = 160.0;

Map<String, Map<String, dynamic>> _unplacedImportedWire() {
  final wire = importedTagWire(TaggedPeople.imported);
  final field =
      wire['ConstellationFieldFetch']!['constellationField']
          as Map<String, dynamic>;
  final projection = field['anchorProjection'] as Map<String, dynamic>;
  projection['anchors'] = <Object?>[];
  return wire;
}

Map<String, Offset> _scenePositions(ConstellationCubit cubit) {
  final snapshot = cubit.graphController.renderSnapshot;
  return {
    for (final id in snapshot.topology.nodesById.keys)
      if (snapshot.resolvePosition(id) case final point?)
        id: Offset(point.x, point.y),
  };
}

Map<String, Offset> _screenPositions(ConstellationCubit cubit) {
  final graph = cubit.graphController;
  final snapshot = graph.renderSnapshot;
  return {
    for (final id in snapshot.topology.nodesById.keys)
      if (snapshot.resolvePosition(id) case final point?)
        id: graph.sceneToViewportLocal(Offset(point.x, point.y)),
  };
}

void _expectSameScreen(
  Map<String, Offset> before,
  Map<String, Offset> after, {
  required String reason,
}) {
  expect(after.keys, unorderedEquals(before.keys), reason: reason);
  for (final id in before.keys) {
    expect(
      (after[id]! - before[id]!).distance,
      lessThan(1),
      reason: '$reason: $id moved from ${before[id]} to ${after[id]}',
    );
  }
}

class _HomeShell extends StatelessWidget {
  const _HomeShell();

  @override
  Widget build(BuildContext context) => AutoTabsRouter(
    routes: [for (final spec in HomeTabSpec.all) spec.rootRoute()],
    duration: Duration.zero,
    transitionBuilder: (_, child, _) => child,
    builder: (context, child) {
      final tabs = AutoTabsRouter.of(context);
      final onField =
          tabs.activeIndex == HomeTabSpec.forTab(HomeTab.constellation).index;
      return Column(
        children: [
          if (!onField) const SizedBox(height: _offerHeight),
          Expanded(
            child: fieldHomeChrome(
              selectedTab: tabs.activeIndex,
              onTabSelected: tabs.setActiveIndex,
              child: child,
            ),
          ),
        ],
      );
    },
  );
}

class _FieldTab extends StatelessWidget {
  const _FieldTab();

  @override
  Widget build(BuildContext context) => const ConstellationScreen();
}

RootStackRouter _homeRouter() => RootStackRouter.build(
  routes: [
    AutoRoute(
      page: PageInfo(HomeRoute.name, builder: (_) => const _HomeShell()),
      path: '/home',
      initial: true,
      children: [
        for (final spec in HomeTabSpec.all)
          AutoRoute(
            page: PageInfo(
              spec.rootRoute().routeName,
              builder: (_) => spec.tab == HomeTab.constellation
                  ? const _FieldTab()
                  : Text('${spec.tab.name}-root'),
            ),
            path: spec.path.split('/').last,
            initial: spec.tab == HomeTab.work,
          ),
      ],
    ),
  ],
);

Future<void> _withPhoneField(
  WidgetTester tester,
  Map<String, Map<String, dynamic>> wire,
  Locale locale,
  Future<void> Function(ConstellationCubit cubit, TabsRouter tabs) check,
) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = kPhoneSurface;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.runAsync(
    () => withRemoteWire(wire, [], (remote) async {
      final realtime = buildTestRealtimeSync();
      final tags = PeopleTagsCase(
        PeopleTagsRepository(remote),
        realtime.case_,
        env: const Env(),
        logger: Logger('PhoneTabReturn'),
      );
      GetIt.I.registerSingleton<PeopleTagsCase>(tags);
      registerEmptyPeopleTags();
      final cubit = ConstellationCubit(
        case_: ConstellationStoreFixture(
          ConstellationRepository(remote),
          accountId: captionViewer.id,
        ).store,
        viewer: captionViewer,
        loadOnCreate: false,
        ownTagIdsOf: tags.tagsOfPerson,
        peopleInTag: tags.peopleInTag,
      );
      final lens = ConstellationTagLensCubit(ownTagIdsOf: tags.tagsOfPerson);
      final selection = constellationSelectionForFieldBodyTests();
      final reselect = HomeTabReselectCubit();
      final router = _homeRouter();
      try {
        await tags.load().timeout(const Duration(seconds: 10));
        await cubit.load().timeout(const Duration(seconds: 10));
        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<ConstellationCubit>.value(value: cubit),
              BlocProvider<ConstellationTagLensCubit>.value(value: lens),
              BlocProvider<ConstellationSelectionCubit>.value(value: selection),
              BlocProvider<HomeTabReselectCubit>.value(value: reselect),
              BlocProvider<GraphPersonContextCubit>(
                create: (_) => FieldBodyTestGraphPersonContextCubit(),
              ),
              BlocProvider<ScreenCubit>(
                create: (_) => ScreenCubit(FakeUiEffectPort()),
              ),
            ],
            child: MaterialApp.router(
              locale: locale,
              theme: TenturaTheme.light(),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              routerConfig: router.config(),
              builder: (_, child) => TenturaResponsiveScope(child: child!),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final tabs = router.innerRouterOf<TabsRouter>(HomeRoute.name)!
          ..setActiveIndex(HomeTabSpec.forTab(HomeTab.constellation).index);
        await tester.pumpAndSettle();
        expect(find.byType(ConstellationViewportOverlay), findsOneWidget);
        await check(cubit, tabs);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        for (var i = 0; i < 4; i++) {
          await tester.pump();
        }
        router.dispose();
        await lens.close();
        await selection.close();
        await reselect.close();
        await cubit.close();
        await GetIt.I.unregister<PeopleTagsCase>();
        await tags.dispose();
        await realtime.port.dispose();
        await tester.pump();
      }
    }),
  );
}

Future<void> _leaveAndReturn(WidgetTester tester, TabsRouter tabs) async {
  tabs.setActiveIndex(HomeTabSpec.forTab(HomeTab.network).index);
  await tester.pumpAndSettle();
  tabs.setActiveIndex(HomeTabSpec.forTab(HomeTab.work).index);
  await tester.pumpAndSettle();
  tabs.setActiveIndex(HomeTabSpec.forTab(HomeTab.constellation).index);
  await tester.pumpAndSettle();
}

void main() {
  for (final locale in const [Locale('en'), Locale('ru')]) {
    testWidgets(
      'untouched phone Field keeps node positions and camera after People → Requests → Field (${locale.languageCode})',
      (tester) async {
        await usePhoneSurface(tester);
        await _withPhoneField(tester, _unplacedImportedWire(), locale, (
          cubit,
          tabs,
        ) async {
          final before = _screenPositions(cubit);
          final camera = fieldCamera(cubit);
          expect(before, isNotEmpty);
          await _leaveAndReturn(tester, tabs);
          _expectSameScreen(
            before,
            _screenPositions(cubit),
            reason: 'tab return ${locale.languageCode}',
          );
          expectSameCamera(cubit, camera);
        });
      },
    );
  }

  testWidgets(
    'hand-placed phone Field keeps node positions after the same tab trip',
    (tester) async {
      await usePhoneSurface(tester);
      await _withPhoneField(
        tester,
        importedTagWire(TaggedPeople.imported),
        const Locale('ru'),
        (cubit, tabs) async {
          final before = _screenPositions(cubit);
          await _leaveAndReturn(tester, tabs);
          _expectSameScreen(
            before,
            _screenPositions(cubit),
            reason: 'hand-placed tab return',
          );
        },
      );
    },
  );

  testWidgets(
    'a camera the user moved does not leave nodes shifted after the tab trip',
    (tester) async {
      await usePhoneSurface(tester);
      await _withPhoneField(
        tester,
        _unplacedImportedWire(),
        const Locale('ru'),
        (cubit, tabs) async {
          final centre = tester.getCenter(
            find.byType(ConstellationViewportOverlay),
          );
          final drag = await tester.startGesture(centre);
          await drag.moveBy(const Offset(40, 30));
          await tester.pump();
          await drag.up();
          await tester.pumpAndSettle();
          expect(
            cubit.graphController.userCameraInputRevision.value,
            isPositive,
          );
          final before = _scenePositions(cubit);
          await _leaveAndReturn(tester, tabs);
          // A camera the viewer moved starts the new visit fitted again
          // (#1200). The hidden resize must not rewrite the seats.
          final after = _scenePositions(cubit);
          expect(after.keys, unorderedEquals(before.keys));
          for (final id in before.keys) {
            expect(
              (after[id]! - before[id]!).distance,
              lessThan(1),
              reason: 'user camera tab return: $id moved',
            );
          }
          final viewport = cubit.graphController.viewportSize!;
          for (final screen in _screenPositions(cubit).values) {
            expect(screen.dx, inInclusiveRange(-1, viewport.width + 1));
            expect(screen.dy, inInclusiveRange(-1, viewport.height + 1));
          }
        },
      );
    },
  );
}
