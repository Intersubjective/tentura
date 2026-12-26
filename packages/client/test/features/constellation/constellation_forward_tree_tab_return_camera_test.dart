@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/features/home/domain/entity/post_join_destination.dart';
import 'package:tentura/features/home/domain/port/home_orientation_preferences_port.dart';
import 'package:tentura/features/home/domain/port/post_join_beacon_handoff_port.dart';
import 'package:tentura/features/home/ui/bloc/home_activation_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_operational_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import '../../support/constellation_composer_screen_harness.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/people_tags_widget_harness.dart';
import '../my_work/my_work_test_support.dart';
import 'fixtures/forward_tree_field.dart';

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

// Real Home and Field; other tab pages are stubs.
class _HomeRouter extends RootStackRouter {
  _HomeRouter(this.field);

  final ConstellationCubit field;

  Widget _fieldPage() => MultiBlocProvider(
    providers: [
      BlocProvider.value(value: field),
      BlocProvider(create: (_) => ConstellationSelectionCubit()),
      BlocProvider<GraphPersonContextCubit>(
        create: (_) => ComposerHarnessContextCubit(),
      ),
    ],
    child: const ConstellationScreen(),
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
                  builder: (_) => switch (spec.tab) {
                    HomeTab.constellation => _fieldPage(),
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

Future<void> _pumpHomeOnField(
  WidgetTester tester,
  ConstellationCubit field,
  Size window,
) async {
  await tester.binding.setSurfaceSize(window);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = window;
  addTearDown(tester.view.reset);
  registerFakeAppNavigator();
  final attention = HomeAttentionCubit(
    buildStubAttentionCase(),
    _Accounts(),
    Logger('field-tree-return-test'),
  );
  final router = _HomeRouter(field);
  GetIt.I
    ..registerSingleton<AuthCubit>(_SignedOutAuth())
    ..registerSingleton<ScreenCubit>(
      ScreenCubit.local(),
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<HomeTabReselectCubit>(
      HomeTabReselectCubit(),
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<InboxOperationalCubit>(
      InboxOperationalCubit(),
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<HomeActivationCubit>(
      HomeActivationCubit(_OrientationPreferences()),
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<HomeAttentionCubit>(
      attention,
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<PostJoinNavigationCubit>(PostJoinNavigationCubit())
    ..registerSingleton<PostJoinBeaconHandoffPort>(_NoInviteHandoff());
  registerEmptyPeopleTags();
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
      builder: (_, child) => TenturaResponsiveScope(child: child!),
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
  field.dismissFieldHoldHint();
  await tester.pumpAndSettle();
}

void main() {
  group('Field camera after a forwarding tree opened from another tab', () {
    for (final window in const [Size(320, 568), Size(375, 667)]) {
      testWidgets(
        'Back returns the person selection, zoom and screen centre the Field '
        'had before leaving it, at $window',
        (tester) async {
          final cubit = treeField(TreeReads());
          await cubit.load();
          await _pumpHomeOnField(tester, cubit, window);
          final screen = find.byType(ConstellationScreen);
          final mounted = tester.element(screen);
          final tabs = AutoTabsRouter.of(mounted);
          final fieldTab = HomeTabSpec.forTab(HomeTab.constellation).index;

          cubit.selectPerson('am');
          await tester.pumpAndSettle();
          final graph = cubit.graphController;
          graph.zoomBy(1.25 / graph.cameraScale);
          await tester.pumpAndSettle();
          Offset centre() => graph.viewportLocalToScene(
            graph.viewportSize!.center(Offset.zero),
          );
          final size = graph.viewportSize!;
          final scale = graph.cameraScale;
          final point = centre();
          expectReadable(cubit);

          tabs.setActiveIndex(HomeTabSpec.forTab(HomeTab.work).index);
          await tester.pumpAndSettle();
          // As in the app, the other tab lays the hidden Field out shorter,
          // and its selection sheet reports the new height.
          final shorter = Size(window.width, window.height - 200);
          await tester.binding.setSurfaceSize(shorter);
          tester.view.physicalSize = shorter;
          await tester.pumpAndSettle();
          await tester.binding.setSurfaceSize(window);
          tester.view.physicalSize = window;
          await tester.pumpAndSettle();
          // The Field is offstage on Work, so ask through the app-wide cubit.
          GetIt.I<ScreenCubit>().showConstellationForwardTreeFor(
            beaconId: treeRequest,
          );
          tabs.setActiveIndex(fieldTab);
          await tester.pumpAndSettle();
          expect(cubit.state.forwardTreeOverlay?.beaconId, treeRequest);
          expect(closeTree, findsOneWidget);

          expect(await tester.binding.handlePopRoute(), isTrue);
          await tester.pumpAndSettle();
          expect(cubit.state.forwardTreeOverlay, isNull);
          expect(closeTree, findsNothing);
          expect(tabs.activeIndex, fieldTab);
          expect(tester.element(screen), same(mounted));
          expect(cubit.state.selectedPersonId, 'am');
          expect(graph.viewportSize, size);
          expect(graph.cameraScale, closeTo(scale, 0.01));
          expect((centre() - point).distance, lessThanOrEqualTo(1));
        },
      );
    }
  });
}
