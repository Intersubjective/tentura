import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_rail_account_footer.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/port/people_tags_repository_port.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/people_tags/ui/screen/people_tags_screen.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/test_realtime_sync.dart';
import '../../support/optional_gate_call.dart';
import '../../support/settings_list_fakes.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

class _SettingsRouteData extends Fake implements RouteData<dynamic> {
  @override
  String get name => SettingsRoute.name;
}

class _RecordingRouter extends Fake implements StackRouter {
  final pushed = <PageRouteInfo>[];

  @override
  RouteData<dynamic> get current => _SettingsRouteData();

  @override
  List<RouteData<dynamic>> get stackData => [current];

  @override
  void popUntil(RoutePredicate predicate, {bool scoped = true}) {}

  @override
  PagelessRoutesObserver get pagelessRoutesObserver => PagelessRoutesObserver();

  @override
  bool canPop({
    bool ignoreChildRoutes = false,
    bool ignoreParentRoutes = false,
    bool ignorePagelessRoutes = false,
  }) => false;

  @override
  Future<T?> push<T extends Object?>(
    PageRouteInfo route, {
    OnNavigationFailure? onFailure,
  }) async {
    pushed.add(route);
    return null;
  }
}

final class _EmptyPeopleTagsRepository implements PeopleTagsRepositoryPort {
  @override
  Future<List<PersonTag>> personTags() async => const [];

  @override
  Future<List<PersonTagMembers>> personTagMemberships() async => const [];

  @override
  Future<List<PersonAutoTag>> personAutoTags() async => const [];

  @override
  Future<PersonTagSuggestionState> personTagSuggestionState() async =>
      const PersonTagSuggestionState(canSuggest: true, disabled: false);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  late TestRealtimeSyncPort realtimePort;
  late PeopleTagsCase peopleTags;

  setUp(() async {
    final repository = _EmptyPeopleTagsRepository();
    final realtime = buildTestRealtimeSync();
    realtimePort = realtime.port;
    peopleTags = PeopleTagsCase(
      repository,
      realtime.case_,
      env: const Env(),
      logger: Logger('test'),
    );
    await peopleTags.load();
    GetIt.I
      ..registerSingleton<PeopleTagsRepositoryPort>(repository)
      ..registerSingleton<PeopleTagsCase>(peopleTags)
      ..registerSingleton<UiEffectPort>(FakeUiEffectPort());
  });

  tearDown(() async {
    await GetIt.I.reset();
    await peopleTags.dispose();
    await realtimePort.dispose();
  });

  Future<RootRouter> pumpAt(
    WidgetTester tester,
    String path, {
    Size size = const Size(900, 1400),
  }) async {
    registerSettingsListFakes();
    final router = RootRouter(
      Logger('test'),
      GetIt.I<AuthCubit>(),
      GetIt.I<SettingsCubit>(),
      PostJoinNavigationCubit(),
    );
    addTearDown(router.dispose);
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp.router(
        locale: const Locale('en'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) =>
            TenturaResponsiveScope(child: child ?? const SizedBox.shrink()),
        routerConfig: router.config(
          deepLinkBuilder: (_) => DeepLink.path(path),
          includePrefixMatches: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  testWidgets('the people tags route is /settings/people-tags', (tester) async {
    expect(kPathPeopleTags, '/settings/people-tags');

    await pumpAt(tester, kPathPeopleTags);

    expect(find.byType(PeopleTagsScreen), findsOneWidget);
  });

  testWidgets(
    'a desktop People tags deep link shows one rail with Me selected',
    (tester) async {
      await pumpAt(
        tester,
        '/settings/people-tags',
        size: const Size(1440, 900),
      );

      final frame = find.byType(HomeRailFrame);
      expect(frame, findsOneWidget);
      expect(tester.widget<HomeRailFrame>(frame).selectedTab, HomeTab.me);
      expect(find.byType(PeopleTagsScreen), findsOneWidget);
      expect(
        find.descendant(of: frame, matching: find.byType(NavigationRail)),
        findsOneWidget,
      );
      final rail = find.byType(NavigationRail);
      expect(rail, findsOneWidget);
      expect(
        tester.widget<NavigationRail>(rail).selectedIndex,
        HomeTabSpec.forTab(HomeTab.me).index,
      );
      final account = find.descendant(
        of: rail,
        matching: find.byType(HomeRailAccountFooter),
      );
      expect(account, findsOneWidget);
      expect(tester.widget<HomeRailAccountFooter>(account).selected, isTrue);
      expect(find.byType(NavigationBar), findsNothing);
    },
  );

  group('Settings entry', () {
    Future<_RecordingRouter> pumpSettings(
      WidgetTester tester, {
      required bool gate,
    }) async {
      registerSettingsListFakes();
      final router = _RecordingRouter();
      await tester.binding.setSurfaceSize(const Size(900, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: RouterScope(
            controller: router,
            stateHash: 0,
            inheritableObserversBuilder: () => const [],
            child: StackRouterScope(
              controller: router,
              stateHash: 0,
              child: TenturaResponsiveScope(
                child:
                    callWithPeopleTagsGate(SettingsScreen.new, gate: gate)!
                        as Widget,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return router;
    }

    testWidgets('a People tags tile opens the People tags screen', (
      tester,
    ) async {
      final router = await pumpSettings(tester, gate: true);

      final tile = find.byKey(const Key('settings.people_tags'));
      expect(tile, findsOneWidget);
      await tester.tap(tile);
      await tester.pumpAndSettle();

      expect(router.pushed.map((r) => r.routeName), [PeopleTagsRoute.name]);
    });

    testWidgets('the tile is hidden while the feature is off', (tester) async {
      await pumpSettings(tester, gate: false);

      expect(find.byKey(const Key('settings.people_tags')), findsNothing);
    });
  });
}
