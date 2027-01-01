import '../../../support/constellation_field_wire_fixture.dart';
import '../../../support/field_journey.dart';
import '../../../support/field_search_wire.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/features/home/domain/entity/post_join_destination.dart';
import 'package:tentura/features/home/domain/port/home_orientation_preferences_port.dart';
import 'package:tentura/features/home/domain/port/post_join_beacon_handoff_port.dart';
import 'package:tentura/features/home/ui/bloc/home_activation_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_operational_cubit.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/beacon_create/ui/screen/beacon_create_screen.dart';
import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/features/context/data/repository/context_repository.dart';
import 'package:tentura/features/context/domain/entity/context_entity.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_composer_sheet.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../../../support/field_toolbar_checks.dart';
import '../../auth/auth_test_helpers.dart';
import '../../my_work/my_work_test_support.dart' show buildStubAttentionCase;
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/calendar_agenda.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/dashboard_calendar.dart';
import 'package:tentura/features/constellation/ui/dashboard/network/dashboard_network.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news_row.dart';
import '../fixtures/field_viewer_session.dart';
import 'dashboard_fixture.dart';
import 'event_queue_journey.dart';
import 'news/news_expectations.dart';

class _SignedInAuth extends Fake implements AuthCubit {
  @override
  AuthState get state =>
      AuthState(currentAccountId: 'a', updatedAt: dashboardMonday);

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _Settings extends Fake implements SettingsCubit {
  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

class _Contexts extends Fake implements ContextRepository {
  @override
  Stream<RepositoryEvent<ContextEntity>> get changes => const Stream.empty();

  @override
  Future<Iterable<String>> fetch({bool fromCache = true}) async => [];
}

/// The two actual composer routes and the wire-backed Field, without the
/// unrelated Home tabs or auth redirects.
class _FieldComposerRouter extends RootRouter {
  _FieldComposerRouter(this.home, PostJoinNavigationCubit postJoin)
    : super(Logger('field-composer'), _SignedInAuth(), _Settings(), postJoin);
  final Widget home;
  final launches = <String>[];

  @override
  List<AutoRoute> get routes => [
    AutoRoute(
      page: PageInfo(HomeRoute.name, builder: (_) => home),
      path: '/',
      initial: true,
    ),
    for (final route in super.routes)
      if (route.path == kPathBeaconNew || route.path == kPathPostNew) route,
  ];
}

class _ComposerVisits extends NavigatorObserver {
  _ComposerVisits(this.routes);
  final List<String> routes;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final name = route.settings.name;
    if (name == BeaconCreateRoute.name || name == PostCreateRoute.name) {
      routes.add(name!);
    }
  }
}

class _ShellAuth extends Fake implements AuthCubit {
  // Avoid mounting account-scoped Posts/Requests providers for stub roots.
  @override
  AuthState get state => AuthState(updatedAt: dashboardMonday);

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _ShellAccounts implements AttentionAccountPort {
  @override
  Stream<String> get currentAccountChanges => const Stream.empty();
}

class _OrientationPreferences extends Fake
    implements HomeOrientationPreferencesPort {}

class _NoHandoff implements PostJoinBeaconHandoffPort {
  @override
  PostJoinDestination? readAndClear() => null;
}

RootStackRouter _homeWithField(Widget field) {
  GetIt.I
    ..registerSingleton<AuthCubit>(_ShellAuth())
    ..registerSingleton<ScreenCubit>(
      ScreenCubit.local(),
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton(
      HomeTabReselectCubit(),
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton(
      HomeActivationCubit(_OrientationPreferences()),
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton(
      HomeAttentionCubit(
        buildStubAttentionCase(),
        _ShellAccounts(),
        Logger('field-home'),
      ),
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton(
      InboxOperationalCubit(),
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton(PostJoinNavigationCubit())
    ..registerSingleton<PostJoinBeaconHandoffPort>(_NoHandoff());
  return RootStackRouter.build(
    routes: [
      AutoRoute(
        page: HomeRoute.page,
        path: '/home',
        initial: true,
        children: [
          for (final spec in HomeTabSpec.all)
            AutoRoute(
              page: spec.shell.page,
              path: spec.path.split('/').last,
              initial: spec.tab == HomeTab.constellation,
              children: [
                AutoRoute(
                  path: '',
                  initial: true,
                  page: PageInfo(
                    spec.rootRoute().routeName,
                    builder: (_) => spec.tab == HomeTab.constellation
                        ? field
                        : Scaffold(body: SizedBox(key: ValueKey(spec.tab))),
                  ),
                ),
              ],
            ),
        ],
      ),
    ],
  );
}

void main() {
  _serverEvents();
  fieldTest(
    'Remote hides clamp the last page and refill the preview without resetting filters',
    (field) async {
      await field.showOverview();
      final dashboard = field.tester
          .element(find.byType(FieldOverview))
          .read<FieldDashboardCubit>();
      final day = dashboardDay(dashboard.state.today, 1);
      dashboard
        ..selectDay(day)
        ..setFilter(DashboardFilter.weekend)
        ..selectCard(4);
      await field.app.settle();
      await replaceDashboardHides(field.app, {'B-tools-4'});
      expect(dashboard.state.carousel.last.id, 'B-tools-5');
      expect(dashboard.state.cardIndex, 4);
      await replaceDashboardHides(field.app, {'B-tools-4', 'B-tools-5'});
      expect(dashboard.state.cardIndex, 3);
      expect(dashboard.state.newCount, 4);
      await replaceDashboardHides(field.app, {});
      expect(dashboard.state.newCount, 6);
      expect(dashboard.state.selectedDay, day);
      expect(dashboard.state.filter, DashboardFilter.weekend);
      expect(field.tester.takeException(), isNull);
    },
    locale: const Locale('ru'),
    window: const Size(375, 667),
    arrange: (server) => server.parts = {
      'requests': [
        for (var i = 0; i < 6; i++)
          fieldRequest('B-tools-$i', 'Нужны инструменты $i'),
      ],
    },
  );

  fieldTest(
    'default Overview keeps its day, filter, carousel, scroll and map after Requests',
    (field) async {
      final tester = field.tester;
      final app = field.app;
      expect(app.address, kPathConstellation);
      final overview = find.byType(FieldOverview);
      final scroll = find
          .descendant(
            of: overview,
            matching: find.byType(SingleChildScrollView),
          )
          .first;
      await app.until(
        'the dashboard content is shown',
        () => scroll.evaluate().isNotEmpty,
      );
      final dashboard = tester.element(overview).read<FieldDashboardCubit>();
      final constellation = tester.element(overview).read<ConstellationCubit>();
      // Visit Map to establish real node positions before testing preservation.
      await tester.tap(
        find.byKey(const Key('constellation.app_bar.view_mode.map')),
      );
      final graph = constellation.graphController;
      Map<String, Offset> positions() => {
        for (final id in graph.renderSnapshot.topology.nodesById.keys)
          id: ?graph.getPositionOrNullForId(id),
      };
      await app.until(
        // The graph can finish placing nodes behind Overview, before the
        // mode selector has rebuilt for the first tap.
        'the map is visible with placed nodes',
        () =>
            overview.evaluate().isEmpty &&
            positions().length >= 2 &&
            !graph.isLayoutSettling,
      );
      await tester.tap(
        find.byKey(const Key('constellation.app_bar.view_mode.overview')),
      );
      await app.settle();
      expect(scroll, findsOneWidget);
      final selected = dashboardDay(dashboard.state.today, 1);
      dashboard
        ..selectDay(selected)
        ..setFilter(DashboardFilter.weekend)
        ..selectCard(1);
      await app.settle();
      final scrollable = find
          .descendant(of: scroll, matching: find.byType(Scrollable))
          .first;
      double offset() =>
          tester.state<ScrollableState>(scrollable).position.pixels;
      await tester.drag(scroll, const Offset(0, -180));
      await app.settle();
      final savedScroll = offset();
      final savedPositions = positions();
      expect(savedScroll, greaterThan(0));
      expect(savedPositions.length, greaterThanOrEqualTo(2));
      final bottom = find.byType(HomeBottomNavigationBar);
      final l10n = L10n.of(tester.element(bottom))!;
      Future<void> tapDestination(String label) async {
        await tester.tap(
          find.descendant(of: bottom, matching: find.text(label)),
        );
        await app.settle();
      }

      await tapDestination(l10n.myWork);
      expect(app.address, kPathMyWork);
      expect(overview, findsNothing);
      await tapDestination(l10n.constellationNavLabel);
      expect(app.address, kPathConstellation);
      expect(
        tester.element(overview).read<FieldDashboardCubit>(),
        same(dashboard),
      );
      expect(
        tester.element(overview).read<ConstellationCubit>(),
        same(constellation),
      );
      expect(dashboard.state.selectedDay, selected);
      expect(dashboard.state.filter, DashboardFilter.weekend);
      expect(dashboard.state.cardIndex, 1);
      expect(offset(), closeTo(savedScroll, 0.1));
      expect(positions(), savedPositions);
      expect(tester.takeException(), isNull);
    },
    path: kPathHome,
    window: const Size(375, 667),
    arrange: (server) {
      server.parts = {
        'requests': [
          for (var i = 0; i < 5; i++)
            fieldRequest('B-tools-$i', 'Need tools $i'),
        ],
      };
    },
  );

  testWidgets(
    'Field Overview keeps wire data, scroll and calendar after visiting Requests',
    (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final session = FieldViewerSession(
        tester,
        overview: true,
        fieldResponse: dashboardWire,
      );
      await session.run(
        () async {
          final overview = find.byType(FieldOverview);
          final dashboard = session.context.read<FieldDashboardCubit>();
          final l10n = L10n.of(session.context)!;
          expect(session.count('a', 'ConstellationFieldFetch'), greaterThan(0));
          expect(
            dashboard.state.all.map((entry) => entry.request.title),
            contains('Need tools'),
          );
          expect(session.field.state.viewMode, ConstellationViewMode.overview);
          final nextWeek = find.byTooltip(l10n.dashboardNextWeek);
          await tester.ensureVisible(nextWeek);
          await session.pump();
          await tester.tap(nextWeek);
          await session.pump();
          final selected = dashboard.state.selectedDay;
          final week = dashboard.state.week.toList();
          expect(selected, isNot(dashboard.state.today));
          expect(week, isNot(contains(dashboard.state.today)));
          final scroll = find
              .descendant(of: overview, matching: find.byType(Scrollable))
              .first;
          double offset() =>
              tester.state<ScrollableState>(scroll).position.pixels;
          final scrolled = offset();
          expect(scrolled, greaterThan(0));
          final bar = find.byType(HomeBottomNavigationBar);
          Finder label(String text) =>
              find.descendant(of: bar, matching: find.text(text));
          await tester.tap(label(l10n.myWork));
          await session.pump();
          expect(overview, findsNothing);
          expect(find.byKey(const ValueKey(HomeTab.work)), findsOneWidget);
          final requestsPosition = tester
              .widget<HomeBottomNavigationBar>(bar)
              .selectedIndex;
          await tester.tap(label(l10n.constellationNavLabel));
          await session.pump();
          expect(overview, findsOneWidget);
          final restored = session.context.read<FieldDashboardCubit>();
          expect(restored, same(dashboard));
          expect(restored.state.selectedDay, selected);
          expect(restored.state.week, week);
          expect(session.field.state.viewMode, ConstellationViewMode.overview);
          expect(offset(), closeTo(scrolled, 0.1));
          expect(tester.takeException(), isNull);
          expect(
            [
              requestsPosition,
              tester.widget<HomeBottomNavigationBar>(bar).selectedIndex,
            ],
            [1, 2],
          );
        },
        compact: true,
        routeHome: _homeWithField,
        routeBuilder: (_, child) => TenturaResponsiveScope(
          child: BlocProvider.value(
            value: GetIt.I<ProfileCubit>(),
            child: child,
          ),
        ),
      );
    },
  );

  for (final visitedGraph in [false, true]) {
    testWidgets(
      'Field creation restores the scrolled Overview on dismissal and composer Back (visited Graph: $visitedGraph)',
      (tester) async {
        final session = FieldViewerSession(
          tester,
          overview: true,
          fieldResponse: () {
            final response = dashboardWire(
              capped: false,
              viewerId: 'a',
              authorId: 'peer',
            );
            final field =
                response['constellationField'] as Map<String, dynamic>;
            final entry =
                (field['requests'] as List<Map<String, Object?>>).single;
            field['requests'] = [
              entry,
              for (var i = 0; i < 10; i++)
                {...entry, 'id': 'req-$i', 'title': 'Request from wire $i'},
            ];
            return response;
          },
        );
        final postJoin = PostJoinNavigationCubit();
        late _FieldComposerRouter router;
        await session.run(
          () async {
            final field = session.field;
            final overview = find.byType(FieldOverview);
            final composer = session.context.read<ConstellationComposerCubit>();
            final viewport = field.graphController;
            final l10n = L10n.of(session.context)!;
            Future<void> tap(Finder widget) async {
              expect(widget.hitTestable(), findsOneWidget);
              await tester.tap(widget);
              await session.pump();
            }

            expect(
              session.count('a', 'ConstellationFieldFetch'),
              greaterThan(0),
            );
            expect(
              session.context.read<FieldDashboardCubit>().state.all.map(
                (entry) => entry.request.title,
              ),
              contains('Need tools'),
            );
            if (visitedGraph) {
              await tap(fieldButton('view_mode.map'));
              expect(field.state.viewMode, ConstellationViewMode.map);
              expect(viewport.viewportSize, isNotNull);
              await tap(fieldButton('view_mode.overview'));
              expect(viewport.viewportSize, isNotNull);
            }
            expect(overview, findsOneWidget);
            final scrollView = find
                .descendant(
                  of: overview,
                  matching: find.byType(SingleChildScrollView),
                )
                .first;
            final scrollable = find
                .descendant(of: scrollView, matching: find.byType(Scrollable))
                .first;
            double offset() =>
                tester.state<ScrollableState>(scrollable).position.pixels;
            await tester.drag(scrollView, const Offset(0, -330));
            await tester.pumpAndSettle();
            final scrolled = offset();
            expect(scrolled, greaterThan(0));
            void restored() {
              expect(overview, findsOneWidget);
              expect(session.field, same(field));
              expect(field.state.viewMode, ConstellationViewMode.overview);
              expect(field.state.isComposing, isFalse);
              expect(composer.createCubit, isNull);
              expect(offset(), closeTo(scrolled, 0.1));
              expect(session.mutations, isEmpty);
              expect(tester.takeException(), isNull);
            }

            final plus = fieldButton('create_here');
            Future<void> openMenu() async {
              await tap(plus);
              expect(fieldCreationMenuLabels(tester), [
                l10n.newBeacon,
                l10n.postsTabNewPost,
                l10n.personCreateEntry,
              ]);
            }

            await openMenu();
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await session.pump();
            expect(fieldCreationMenuLabels(tester), isEmpty);
            restored();

            await openMenu();
            await tap(find.text(l10n.personCreateEntry));
            final sheetTitle = find.text(l10n.personCreateTitle);
            expect(sheetTitle.hitTestable(), findsOneWidget);
            Navigator.of(tester.element(sheetTitle)).pop();
            await session.pump();
            expect(sheetTitle, findsNothing);
            restored();

            final routes = <String>[];
            for (final (label, screen, path, route) in [
              (
                l10n.newBeacon,
                BeaconCreateScreen,
                kPathBeaconNew,
                BeaconCreateRoute.name,
              ),
              (
                l10n.postsTabNewPost,
                PostCreateScreen,
                kPathPostNew,
                PostCreateRoute.name,
              ),
            ]) {
              await openMenu();
              await tap(find.text(label));
              final destination = find.byType(screen);
              expect(destination, findsOneWidget);
              expect(Uri.parse(router.currentUrl).path, path);
              routes.add(route);
              expect(router.launches, routes);
              expect(find.byType(ConstellationComposerSheet), findsNothing);
              expect(composer.createCubit, isNull);
              expect(field.state.isComposing, isFalse);
              await tester.binding.handlePopRoute();
              await session.pump();
              expect(destination, findsNothing);
              expect(Uri.parse(router.currentUrl).path, '/');
              restored();
            }
          },
          compact: true,
          wireComposerWrites: true,
          routeHome: (home) {
            router = _FieldComposerRouter(home, postJoin);
            GetIt.I
              ..registerSingleton<AppNavigator>(router)
              ..registerSingleton(ClipboardImageRepository())
              ..registerSingleton(ImageRepository())
              ..registerSingleton<Env>(const Env(googleMapsApiKey: 'test-key'))
              ..registerSingleton<AuthCase>(
                buildTestAuthCase(EmptyAuthLocal(), EmptyAuthRemote()),
              )
              ..registerSingleton<ContextRepository>(_Contexts())
              ..registerSingleton<PhantomRepositoryPort>(
                PhantomRepository(session.remote),
              );
            return router;
          },
          routeBuilder: (_, child) => MultiBlocProvider(
            providers: [
              BlocProvider.value(value: GetIt.I<ProfileCubit>()),
              BlocProvider(
                create: (_) => ScreenCubit.local(GetIt.I<UiEffectPort>()),
              ),
            ],
            child: TenturaResponsiveScope(child: child!),
          ),
          navigatorObservers: () => [_ComposerVisits(router.launches)],
        );
      },
    );
  }

  for (final compact in [true, false]) {
    testWidgets(
      'real Field opens Overview, search and graph; compact=$compact',
      (tester) async {
        final session = FieldViewerSession(
          tester,
          overview: true,
          fieldResponse: dashboardWire,
        );
        await session.run(() async {
          expect(session.field.state.viewMode, ConstellationViewMode.overview);
          final dashboard = session.context.read<FieldDashboardCubit>();
          final state = dashboard.state;
          expect(state.count(state.all.length), '1+');
          final entry = state.onDay(dashboardMonday).single;
          expect(entry.isNew, isTrue);
          expect(entry.author?.displayName, 'Ann');
          expect(entry.request.addressLabel, 'Orchard');
          expect(entry.request.viewerIsRoomParticipant, isFalse);
          final news = find.byType(DashboardNews);
          final network = find.byType(DashboardNetwork);
          final calendar = find.byType(DashboardCalendar);
          expect(
            tester.getTopLeft(network).dy - tester.getBottomLeft(news).dy,
            greaterThanOrEqualTo(tester.element(network).tt.cardGap),
          );
          final weekCard = find.descendant(
            of: calendar,
            matching: find.byType(TenturaTechCard),
          );
          final weekTop = tester.getTopLeft(weekCard.first).dy;
          if (compact) {
            expect(find.bySemanticsLabel('Обзор'), findsOneWidget);
            expect(
              tester.getTopLeft(calendar).dy - tester.getBottomLeft(network).dy,
              greaterThanOrEqualTo(tester.element(network).tt.cardGap),
            );
          } else {
            final newsCard = find.descendant(
              of: news,
              matching: find.byType(TenturaTechCardStatic),
            );
            expect(weekTop, tester.getTopLeft(newsCard.first).dy);
            expect(
              tester.getTopLeft(calendar).dx,
              greaterThan(tester.getTopLeft(network).dx),
            );
          }
          await tester.tap(
            find.byKey(const Key('constellation.app_bar.search')),
          );
          await session.pump();
          expect(session.field.fieldSearch.isOpen, isTrue);
          session.field.fieldSearch.back();
          await session.pump();
          await dashboard.markAll();
          await session.pump();
          expect(news, findsNothing);
          if (!compact) {
            final carousel = find.descendant(
              of: network,
              matching: find.byType(PageView),
            );
            expect(tester.getTopLeft(weekCard.first).dy, weekTop);
            expect(tester.getTopLeft(carousel).dy, weekTop);
          }
          await dashboard.undo();
          await session.pump();
          expect(news, findsOneWidget);
          await tester.tap(
            find.byKey(const Key('constellation.app_bar.view_mode.map')),
          );
          await session.pump();
          expect(session.field.state.viewMode, ConstellationViewMode.map);
          expect(network, findsNothing);
          await tester.tap(
            find.byKey(const Key('constellation.app_bar.view_mode.overview')),
          );
          await session.pump();
          expect(network, findsOneWidget);
          expect(tester.takeException(), isNull);
        }, compact: compact);
      },
    );
    testWidgets(
      'Overview keeps a pinned open Request after a Field refresh; compact=$compact',
      (tester) async {
        final beforePin = compact ? 'Нужны инструменты' : 'Need tools';
        final afterPin = compact ? 'Нужна лестница' : 'Need a ladder';
        final other = compact ? 'Нужен транспорт' : 'Need transport';
        final closed = compact ? 'Сбор завершён' : 'Collection finished';
        var pinned = false;
        final session = FieldViewerSession(
          tester,
          overview: true,
          fieldResponse: () {
            final response = dashboardWire(
              capped: false,
              viewerId: 'a',
              authorId: 'peer',
            );
            final field =
                response['constellationField'] as Map<String, dynamic>;
            final template =
                (field['requests'] as List<Map<String, Object?>>).single;
            final request = {...template, 'title': beforePin};
            field['requests'] = [
              if (!pinned) request,
              {...template, 'id': 'req-other', 'title': other},
            ];
            if (pinned) {
              final refreshedAt = dashboardMonday
                  .add(const Duration(minutes: 1))
                  .toUtc()
                  .toIso8601String();
              field['loadedAt'] = refreshedAt;
              final projection =
                  field['anchorProjection'] as Map<String, dynamic>;
              projection['revision'] = '2';
              projection['anchors'] = [
                for (final (index, id) in [
                  'req-a',
                  'req-closed',
                  'req-no-access',
                ].indexed)
                  {
                    '__typename': 'v2_ConstellationAnchor',
                    'targetKind': 'BEACON',
                    'targetId': id,
                    'xUnits': index + 1.0,
                    'yUnits': 1.0,
                    'coordinateSpaceVersion': 1,
                    'revision': '2',
                    'placedAt': refreshedAt,
                  },
              ];
              // FULL omits a pinned peer Request from the ordinary collection.
              projection['pinnedRequests'] = [
                {...request, 'title': afterPin},
                {
                  ...template,
                  'id': 'req-closed',
                  'title': closed,
                  'status': 6,
                  'pinState': 'closed',
                },
                {
                  ...template,
                  'id': 'req-no-access',
                  'title': '',
                  'authorId': '',
                  'startAt': null,
                  'addressLabel': null,
                  'lastActivityAt': null,
                  'viewerIsRoomParticipant': false,
                  'pinState': 'noAccess',
                },
              ];
            }
            return response;
          },
        );
        Finder newsTitle(String title) => find.descendant(
          of: find.byType(DashboardNews),
          matching: find.textContaining(title, findRichText: true),
        );
        await session.run(() async {
          expect(newsTitle(beforePin).hitTestable(), findsOneWidget);
          expect(newsTitle(other).hitTestable(), findsOneWidget);
          final fullReads = session.fullFieldReads;

          pinned = true;
          await session.refreshField();

          expect(session.fullFieldReads, greaterThan(fullReads));
          expect(newsTitle(beforePin), findsNothing);
          expect(newsTitle(other).hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
          expect(newsTitle(afterPin).hitTestable(), findsOneWidget);
          expect(newsTitle(closed), findsNothing);
          expect(find.byType(DashboardNewsRow), findsNWidgets(2));
        }, compact: compact);
      },
    );
  }
}

void _serverEvents() {
  _browseQueue();
  for (final size in [queuePhone, queueWide]) {
    queueTest(
      'Overview at $size keeps the new count independent through dismissal, batch undo and arrival',
      (field, peer) async {
        final tester = field.tester;
        final requests = find.byType(DashboardNetwork);
        final calendar = find.byType(DashboardCalendar);
        final news = tester.getRect(eventsPanel);
        expect(news.bottom, lessThanOrEqualTo(tester.getRect(requests).top));
        if (size == queuePhone) {
          expect(
            tester.getRect(requests).bottom,
            lessThanOrEqualTo(tester.getRect(calendar).top),
          );
        } else {
          expect(news.right, lessThanOrEqualTo(tester.getRect(calendar).left));
          expect(
            tester.getRect(requests).right,
            lessThanOrEqualTo(tester.getRect(calendar).left),
          );
        }
        const original = [longTitle, 'Сарай', 'Книги'];
        const remaining = [longTitle, 'Книги', 'Деревья'];
        field.preview(5, 3, original);
        for (final control in [
          inSurface(eventsPanel, find.text('События')),
          eventText(longTitle),
          inSurface(eventsPanel, find.text('5')),
          markQueue,
          allEvents,
        ]) {
          await field.bring(control);
        }
        expect(tester.takeException(), isNull);
        await field.dismiss(1);
        expect(argument(peer.writes.last, 'eventKey'), peer.rows[1]['key']);
        field.preview(4, 3, remaining);
        await field.tapQueue(undoButton);
        field.preview(5, 3, original);
        await field.dismiss(1);
        expect(argument(peer.writes.last, 'eventKey'), peer.rows[1]['key']);
        field.preview(4, 3, remaining);
        final scope = peer.lastSelection;
        await field.tapQueue(markQueue);
        expect(peer.commands, [readOne, undoRead, readOne, readAll]);
        expect(argument(peer.writes.last, 'selection'), scope);
        field.preview(0, 0, []);
        peer.rows.insert(0, dashboardEvent('late', title: 'Рассада'));
        field.server.parts['requests'] = [
          onMonday('late', 'Рассада'),
          ...field.server.parts['requests']! as List,
        ];
        await field.refreshQueue();
        field.preview(1, 1, ['Рассада']);
        await field.tapQueue(undoButton);
        field.preview(5, 4, ['Рассада', longTitle, 'Книги']);
        expect(peer.commands, [readOne, undoRead, readOne, readAll, undoRead]);
        expect(field.dashboard.state.news.map((e) => e.title), [
          'Рассада',
          ...remaining,
          'Инструменты',
        ]);
        await field.tapQueue(allEvents);
        expect(eventText('Сарай'), findsNothing);
        expect(eventText('Рассада'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await field.openDetails(eventText('Книги'), 'books', peer);
      },
      rows: mixedEvents(firstTitle: longTitle),
      window: size,
    );
  }

  for (final source in [
    'preview',
    'Events All',
    'carousel',
    'Requests All',
    'week',
    'month',
  ]) {
    queueTest(
      'opening from $source consumes the selected Request, then only the remaining closure',
      (field, peer) async {
        field.preview(3, 1, ['Сад', 'Сад', 'Сарай']);
        await field.tapQueue(
          inSurface(find.byType(DashboardCalendar), find.text('12')),
        );
        expectMarkers(true);
        await field.tapQueue(
          inSurface(find.byType(DashboardCalendar), find.text('11')),
        );
        final pushed = source.endsWith('All') || source == 'month';
        if (source == 'Events All') await field.tapQueue(allEvents);
        if (source == 'Requests All') await field.tapQueue(find.text('Все 1'));
        if (source == 'month') await field.tapQueue(find.text('Месяц'));
        final target = switch (source) {
          'week' ||
          'month' => inSurface(find.byType(CalendarAgenda), find.text('Сад')),
          'carousel' || 'Requests All' => inSurface(
            find.byType(DashboardNetwork),
            find.text('Сад'),
          ),
          _ => eventText('Сад').first,
        };
        expect(peer.commands, isEmpty);
        if (pushed) expect(pushedDashboard, findsOneWidget);
        await field.openDetails(
          pushed ? inSurface(pushedDashboard, target) : target,
          'garden',
          peer,
        );
        if (pushed) await field.app.goBack();
        field.preview(1, 0, ['Сарай']);
        expect(undoButton, findsNothing);
        await field.tapQueue(
          inSurface(find.byType(DashboardCalendar), find.text('12')),
        );
        expectMarkers(false);
        expect(peer.commands, [openRequest]);
        await field.openDetails(eventText('Сарай'), 'barn', peer);
        field.preview(0, 0, []);
      },
      rows: [
        ...pairedEvents(),
        dashboardEvent('barn', type: 'closure', title: 'Сарай'),
      ],
    );
  }

  for (final full in [false, true]) {
    queueTest(
      'a closure alone replaces empty Overview, survives undo and opens from ${full ? 'All' : 'preview'}',
      (field, peer) async {
        final empty = find.text('В вашей сети пока нет открытых запросов');
        expect(field.dashboard.state.all, isEmpty);
        field.preview(1, 0, ['Сарай']);
        expect(empty, findsNothing);
        await field.dismiss(0);
        expect(empty, findsOneWidget);
        await field.tapQueue(undoButton);
        field.preview(1, 0, ['Сарай']);
        expect(empty, findsNothing);
        if (full) await field.tapQueue(allEvents);
        await field.openDetails(eventText('Сарай'), 'barn', peer);
        expect(peer.commands, [readOne, undoRead, openRequest]);
        if (full) await field.app.goBack();
        expect(empty, findsOneWidget);
      },
      rows: [dashboardEvent('barn', type: 'closure', title: 'Сарай')],
    );
  }
}

void _browseQueue() {
  final events = [
    ...mixedEvents(),
    for (var i = 0; i < 20; i++) dashboardEvent('item-$i', title: 'Грядка $i'),
  ];
  queueTest(
    'browsing is read-free and dismissal and Undo preserve the selected day, filter, card, offset, Graph and pin',
    (field, peer) async {
      final tester = field.tester;
      final state = field.dashboard;
      void unread() {
        expect(peer.commands, isEmpty);
        expect(
          field.server.mutations.where((m) => m.startsWith('dashboard')),
          isEmpty,
        );
        field.preview(25, 23, ['Сад', 'Сарай', 'Книги']);
      }

      unread();
      await field.tapQueue(
        find.byKey(const Key('constellation.app_bar.view_mode.map')),
      );
      expect(field.isMap, isTrue);
      final defaults = field.arrangement;
      await field.openFilters();
      await field.choose(field.filter('location.unspecified'));
      final arrangement = field.arrangement;
      expect(arrangement, isNot(defaults));
      Navigator.of(tester.element(field.filter('location.any'))).pop();
      await field.app.settle();
      await field.showOverview();
      unread();
      await field.tapQueue(find.byTooltip('Следующий запрос'));
      expect(state.state.cardIndex, 1);
      final card = state.state.carousel[1].request.title;
      Future<void> scrollAndReturn() async {
        final list = inSurface(
          pushedDashboard,
          find.byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          ),
        ).first;
        final position = tester.state<ScrollableState>(list).position;
        final before = position.pixels;
        await tester.drag(list, const Offset(0, -180));
        await field.app.settle();
        expect(position.pixels, greaterThan(before));
        expect(state.state.totalUnread, 25);
        expect(state.state.newCount, 23);
        await field.app.goBack();
        unread();
      }

      await field.tapQueue(allEvents);
      await scrollAndReturn();
      await field.tapQueue(find.text('Все 24'));
      await field.tapQueue(inSurface(pushedDashboard, find.text('На неделе')));
      expect(state.state.filter, DashboardFilter.week);
      await scrollAndReturn();
      await field.tapQueue(find.text('Все 24'));
      tester
          .state<ScrollableState>(
            inSurface(pushedDashboard, find.byType(Scrollable)).first,
          )
          .position
          .jumpTo(0);
      await field.app.settle();
      await field.tapQueue(inSurface(pushedDashboard, find.text('В выходные')));
      expect(state.state.filter, DashboardFilter.weekend);
      await field.app.goBack();
      unread();
      await field.tapQueue(find.text('Месяц'));
      await scrollAndReturn();
      await field.tapQueue(
        inSurface(find.byType(DashboardCalendar), find.text('12')),
      );
      expect(state.state.selectedDay.day, 12);
      await field.tapQueue(find.byTooltip('Следующая неделя'));
      expect(state.state.selectedDay.day, 19);
      unread();
      final scroll = inSurface(
        find.byType(FieldOverview),
        find.byType(Scrollable),
      ).first;
      double offset() => tester.state<ScrollableState>(scroll).position.pixels;
      await field.resize(const Size(1440, 560));
      tester.state<ScrollableState>(scroll).position.jumpTo(55);
      await field.app.settle();
      final saved = offset();
      expect(saved, greaterThan(0));
      void preserved() {
        expect(field.arrangement, arrangement);
        expect(
          field.cubit.state.confirmedProjection!.pinnedRequests.map(
            (e) => e.id,
          ),
          ['pinned'],
        );
        expect(state.state.all.map((e) => e.id), contains('pinned'));
        expect(state.state.selectedDay, DateTime(2028, 9, 19));
        expect(state.state.filter, DashboardFilter.weekend);
        expect(state.state.cardIndex, 1);
        expect(
          inSurface(
            find.byType(DashboardNetwork),
            find.text(card),
          ).hitTestable(),
          findsOneWidget,
        );
        expect(offset(), closeTo(saved, .1));
      }

      preserved();
      await tester.tap(crossAt(1).hitTestable());
      await field.app.settle();
      field.preview(24, 23, ['Сад', 'Книги', 'Деревья']);
      preserved();
      await tester.tap(undoButton.hitTestable());
      await field.app.settle();
      field.preview(25, 23, ['Сад', 'Сарай', 'Книги']);
      expect(peer.commands, [readOne, undoRead]);
      preserved();
      await field.openDetails(eventText('Сарай'), 'barn', peer);
      field.preview(24, 23, ['Сад', 'Книги', 'Деревья']);
    },
    rows: events,
    arrange: (server) {
      final wire = constellationFieldWire(
        now: dashboardMonday,
        viewerId: 'viewer',
        phantoms: [],
        anchors: [
          {
            '__typename': 'v2_ConstellationAnchor',
            'targetKind': 'BEACON',
            'targetId': 'pinned',
            'xUnits': 1.0,
            'yUnits': 2.0,
            'coordinateSpaceVersion': 1,
            'revision': '1',
            'placedAt': dashboardMonday.toUtc().toIso8601String(),
          },
        ],
      );
      final projection =
          (wire['constellationField'] as Map)['anchorProjection'] as Map;
      projection['pinnedRequests'] = [
        onMonday('pinned', 'Закреплённый запрос'),
      ];
      server.parts = {
        'anchorProjection': projection,
        'requests': [
          for (final row in events)
            if (row['type'] == 'newRequest')
              onMonday(row['beaconId']! as String, row['title']! as String),
        ],
      };
    },
  );
}
