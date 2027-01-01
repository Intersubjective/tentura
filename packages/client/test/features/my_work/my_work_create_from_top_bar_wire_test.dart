import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/use_case/beacon_create_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/beacon_create/ui/screen/beacon_create_screen.dart';
import 'package:tentura/features/context/data/repository/context_repository.dart';
import 'package:tentura/features/context/domain/entity/context_entity.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../support/remote_wire_harness.dart';
import '../auth/auth_test_helpers.dart';
import '../home/ui/rail_expectations.dart';
import 'my_work_offer_wire_support.dart';
import 'requests_title_test_support.dart';

class _DraftDeskWire extends DeskOfferWireServer {
  _DraftDeskWire() {
    status = BeaconStatus.draft;
  }

  static const titlePrefix = 'Wire request draft ';
  final titles = [
    for (var index = 0; index < 24; index++) '$titlePrefix$index',
  ];

  @override
  Future<Map<String, dynamic>> respond(WireSent request) async {
    final response = await super.respond(request);
    if (request.operationName != 'MyWorkInit') return response;
    final template =
        (response['authoredNonArchived'] as List).single
            as Map<String, dynamic>;
    return {
      ...response,
      'authoredNonArchived': [
        for (final (index, title) in titles.indexed)
          {
            ...template,
            'id': 'Bdraft${index.toString().padLeft(6, '0')}',
            'title': title,
          },
      ],
    };
  }
}

class _Settings extends Fake implements SettingsCubit {
  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

class _EmptyContexts extends Fake implements ContextRepository {
  @override
  Stream<RepositoryEvent<ContextEntity>> get changes => const Stream.empty();

  @override
  Future<Iterable<String>> fetch({bool fromCache = true}) async => [];
}

/// The real root navigation methods and composer route, without unrelated
/// Home tabs. Requests is mounted at the same path as in the app.
class _RequestsRouter extends RootRouter {
  _RequestsRouter(this.requests, PostJoinNavigationCubit postJoin)
    : super(
        Logger('requests-composer'),
        GetIt.I<AuthCubit>(),
        _Settings(),
        postJoin,
      );

  final Widget requests;

  @override
  List<AutoRoute> get routes => [
    AutoRoute(
      page: PageInfo(MyWorkRoute.name, builder: (_) => requests),
      path: kPathMyWork,
      initial: true,
    ),
    super.routes.singleWhere((route) => route.path == kPathBeaconNew),
  ];
}

void main() {
  setUpRequestsTitleTests();

  for (final size in [const Size(375, 667), requestsDesktop]) {
    testWidgets(
      '$size opens the composer from the wire Requests list and Back restores the selected, scrolled list',
      (tester) async {
        final server = _DraftDeskWire();
        final postJoin = PostJoinNavigationCubit();
        GetIt.I
          ..registerSingleton<Env>(const Env(googleMapsApiKey: 'test-key'))
          ..registerSingleton<AuthCase>(
            buildTestAuthCase(EmptyAuthLocal(), EmptyAuthRemote()),
          )
          ..registerSingleton<ContextRepository>(_EmptyContexts())
          ..registerSingleton<BeaconCreateCase>(buildBeaconCreateCase());

        late _RequestsRouter router;
        await withOfferDesk(
          tester,
          server,
          (desk, sent, _, _) async {
            expect(
              sent.map((request) => request.operationName),
              contains('MyWorkInit'),
            );
            final semantics = tester.ensureSemantics();
            try {
              final drafts = requestsChip('Drafts');
              await tester.ensureVisible(drafts);
              expect(drafts.hitTestable(), findsOneWidget);
              await tester.tap(drafts);
              await tester.pumpAndSettle();
              expect(
                tester
                    .getSemantics(drafts)
                    .getSemanticsData()
                    .flagsCollection
                    .isSelected,
                Tristate.isTrue,
              );
              expect(desk.state.filter, MyWorkFilter.drafts);
              final titles = find
                  .textContaining(_DraftDeskWire.titlePrefix)
                  .hitTestable();
              expect(titles, findsWidgets);

              await tester.drag(requestsListScrollable, const Offset(0, -350));
              await tester.pumpAndSettle();
              double offset() => tester
                  .state<ScrollableState>(requestsListScrollable)
                  .position
                  .pixels;
              final scrolled = offset();
              expect(scrolled, greaterThan(0));
              expect(titles, findsWidgets);
              final wireTitle = server.titles.firstWhere(
                (title) => find.text(title).hitTestable().evaluate().isNotEmpty,
              );

              final desktop = size == requestsDesktop;
              if (desktop) {
                expect(requestsBar, findsNothing);
                await tester.tap(railFab);
                await tester.pumpAndSettle();
              }
              final add = desktop
                  ? find.text('Request')
                  : requestsAdd('New request');
              expect(add.hitTestable(), findsOneWidget);
              await tester.tap(add);
              await tester.pumpAndSettle();
              final composer = find.byType(BeaconCreateScreen);
              expect(composer, findsOneWidget);
              final location = Uri.parse(router.currentUrl);
              expect(location.path, kPathBeaconNew);
              expect(location.queryParameters, isEmpty);
              final back = descendantOf(
                composer,
                find.byIcon(Icons.arrow_back),
              );
              expect(back.hitTestable(), findsOneWidget);
              await tester.tap(back);
              await tester.pumpAndSettle();

              expect(composer, findsNothing);
              expect(router.currentUrl, kPathMyWork);
              // The filter chips may be off-screen at the saved offset.
              expect(desk.state.filter, MyWorkFilter.drafts);
              expect(offset(), closeTo(scrolled, 0.1));
              expect(find.text(wireTitle).hitTestable(), findsOneWidget);
              expect(tester.takeException(), isNull);
            } finally {
              semantics.dispose();
            }
          },
          mountDesk: (tester, desk) async {
            final effects = GetIt.I<UiEffectPort>();
            final screen = ScreenCubit.local(effects);
            addTearDown(screen.close);
            await mountRequests(
              tester,
              desk,
              screen: screen,
              size: size,
              shell: (requests) {
                router = _RequestsRouter(
                  HomeRailFrame(selectedTab: HomeTab.work, child: requests),
                  postJoin,
                );
                addTearDown(router.dispose);
                GetIt.I.registerSingleton<AppNavigator>(router);
                return MaterialApp.router(
                  theme: TenturaTheme.light(),
                  localizationsDelegates: L10n.localizationsDelegates,
                  supportedLocales: L10n.supportedLocales,
                  locale: const Locale('en'),
                  builder: (_, child) => TenturaResponsiveScope(
                    child: UiEffectHandler(effects: effects, child: child!),
                  ),
                  routerConfig: router.config(),
                );
              },
            );
          },
        );
      },
    );
  }
}
