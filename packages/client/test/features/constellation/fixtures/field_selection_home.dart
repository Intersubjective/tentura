import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/app/router/home_tab_branches.dart';
import 'package:tentura/app/router/root_router.dart' show HomeRoute;
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart'
    show ConstellationCubit;
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../ui/effect/fake_ui_effect_port.dart';
import 'constellation_reference_fixture.dart';

/// The screen, not the test, subscribes to tab visibility and router Back.
/// Only the other tabs and the Field's DI route wrapper are replaced.
Future<({TabsRouter tabs, ConstellationSelectionCubit selection})>
mountFieldHome(
  WidgetTester tester, {
  ConstellationCubit? cubit,
  int homeIndex = -1,
  ConstellationSelectionCubit Function()? createSelection,
}) async {
  final field = cubit ?? await loadReferenceCubit();
  final router = RootStackRouter.build(
    routes: [
      AutoRoute(
        page: PageInfo(
          HomeRoute.name,
          builder: (_) => AutoTabsRouter(
            routes: [for (final spec in HomeTabSpec.all) spec.rootRoute()],
            homeIndex: homeIndex,
            duration: Duration.zero,
            transitionBuilder: (_, child, _) => child,
            builder: (_, child) => child,
          ),
        ),
        path: '/home',
        initial: true,
        children: [
          for (final spec in HomeTabSpec.all)
            AutoRoute(
              page: PageInfo(
                spec.rootRoute().routeName,
                builder: (_) => spec.tab == HomeTab.constellation
                    ? Builder(builder: (_) => const ConstellationScreen())
                    : Text('${spec.tab.name}-root'),
              ),
              path: spec.path.split('/').last,
              initial: spec.tab == HomeTab.work,
            ),
        ],
      ),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    router.dispose();
    if (cubit == null) await field.close();
  });
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider.value(value: field),
        BlocProvider(
          create: (_) =>
              createSelection?.call() ?? ConstellationSelectionCubit(),
        ),
        BlocProvider(create: (_) => HomeTabReselectCubit()),
        BlocProvider<GraphPersonContextCubit>(
          create: (_) => FieldBodyTestGraphPersonContextCubit(),
        ),
        BlocProvider(create: (_) => ScreenCubit(FakeUiEffectPort())),
      ],
      child: MaterialApp.router(
        locale: const Locale('ru'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        routerConfig: router.config(),
        builder: (_, child) => TenturaResponsiveScope(child: child!),
      ),
    ),
  );
  await tester.pump();
  final tabs = router.innerRouterOf<TabsRouter>(HomeRoute.name)!;
  tabs.setActiveIndex(HomeTabSpec.forTab(HomeTab.constellation).index);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  final context = tester.element(find.byType(ConstellationBody));
  return (tabs: tabs, selection: context.read<ConstellationSelectionCubit>());
}

Future<void> switchFieldToWork(WidgetTester tester, TabsRouter tabs) async {
  final work = HomeTabSpec.forTab(HomeTab.work).index;
  tabs.setActiveIndex(work);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  expect(tabs.activeIndex, work);
  expect(find.text('work-root'), findsOneWidget);
  expect(find.byType(ConstellationBody), findsNothing);
}
