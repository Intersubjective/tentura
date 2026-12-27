import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/feed_session_registry.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_summary.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import '../../support/attention_case_factory.dart';
import '../../support/attention_repository_fake_base.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/forward/ui/message/forward_messages.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_item.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_cubit.dart';
import 'package:tentura/features/inbox/ui/screen/inbox_rejected_screen.dart';
import 'package:tentura/features/inbox/ui/screen/inbox_screen.dart';
import 'package:tentura/features/inbox/ui/screen/inbox_watching_screen.dart';
import 'package:tentura/features/inbox/ui/widget/activity_filter_pane.dart';
import 'package:tentura/features/inbox/ui/widget/inbox_watchlist_row.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/noop_posts_case.dart';
import '../block/support/controllable_block_case.dart';
import '../updates/support/noop_invite_setup_port.dart';
import 'inbox_case_test.dart'
    show FakeInboxRepository, buildTestBeaconThreadsCase, buildTestInboxCase;
import 'package:tentura/features/inbox/domain/use_case/inbox_case.dart';
import '../../support/noop_attention_actor_profiles.dart';

class _HarnessRouter extends Mock implements StackRouter {
  int pushCount = 0;
  PageRouteInfo? lastPush;
  PageRouteInfo? replacement;

  @override
  Future<T?> replace<T extends Object?>(
    PageRouteInfo route, {
    OnNavigationFailure? onFailure,
  }) async {
    replacement = route;
    return null;
  }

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
    pushCount++;
    lastPush = route;
    return null;
  }
}

class _TestInboxCubit extends Cubit<InboxState> implements InboxCubit {
  _TestInboxCubit(super.initial);

  @override
  void clearPendingMovedNudge() {
    emit(state.copyWith(pendingMovedNudge: null));
  }

  @override
  Future<bool> fetch({bool showLoading = true, bool showError = true}) async =>
      true;

  @override
  Future<void> setWatching(String beaconId) async {}

  @override
  Future<void> stopWatching(String beaconId) async {}

  @override
  Future<void> dismiss(String beaconId, {String note = ''}) async {}

  @override
  Future<void> reject(String beaconId, {String message = ''}) async {}

  @override
  Future<void> unreject(String beaconId) async {}

  @override
  Future<void> dismissTombstone(String beaconId) async {}
}

class _TestProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'viewer', displayName: 'Viewer'),
  );

  @override
  Stream<ProfileState> get stream =>
      Stream<ProfileState>.value(state).asBroadcastStream();

  @override
  bool get isClosed => false;

  @override
  Future<void> close() async {}
}

class _Accounts implements AttentionAccountPort {
  final _changes = StreamController<String>.broadcast();

  @override
  Stream<String> get currentAccountChanges => _changes.stream;

  Future<void> close() => _changes.close();
}

class _Repository extends AttentionRepositoryFake {
  @override
  Future<AttentionFeed> fetch({
    required AttentionView view,
    String? cursor,
    String? search,
    int limit = 50,
    AttentionSurface? surface,
  }) async => const AttentionFeed(
    summary: AttentionSummary(),
    page: AttentionFeedPage(),
  );

  @override
  Future<Set<String>> unreadForBeacons(Set<String> beaconIds) async => {};

  @override
  Future<Set<String>> liveObligationBeacons() async => const {};

  @override
  Future<int> markAllSeen({AttentionSurface? surface}) async => 0;

  @override
  Future<int> markSeen(List<String> ids) async => 0;

  @override
  Future<int> markUnseen(List<String> ids) async => 0;

  @override
  Future<int> settle({required String receiptId, required String kind}) async =>
      0;
}

InboxItem _watchingItem(
  String id,
  String title, {
  String authorId = 'author-1',
}) {
  final at = DateTime.utc(2026, 6, 20);
  final beacon = Beacon(
    id: id,
    title: title,
    author: Profile(id: authorId, displayName: 'Author'),
    createdAt: at,
    updatedAt: at,
  );
  return InboxItem(
    beaconId: id,
    latestForwardAt: at,
    beacon: beacon,
    status: InboxItemStatus.watching,
  );
}

Future<void> _pumpInboxOverflow(
  WidgetTester tester, {
  required _HarnessRouter router,
  required List<InboxItem> items,
}) async {
  final inboxCubit = _TestInboxCubit(
    InboxState(
      items: items,
      status: const StateIsSuccess(),
      projectionLoaded: true,
      currentUserId: 'viewer',
    ),
  );
  unawaited(inboxCubit.close());

  final accounts = _Accounts();
  unawaited(accounts.close());
  final sync = buildTestRealtimeSync();
  registerNoopPostsCase(sync.case_);
  unawaited(sync.port.dispose());
  final attentionCase = buildAttentionCase(
    repository: _Repository(),
    accounts: accounts,
    realtimeSyncCase: sync.case_,
    blockCase: noopBlockCase(),
    feedSessions: FeedSessionRegistry(),
    logger: Logger('inbox-watching-test'),
  );
  unawaited(attentionCase.dispose());
  if (GetIt.I.isRegistered<AttentionCase>()) {
    GetIt.I.unregister<AttentionCase>();
  }
  GetIt.I.registerSingleton<AttentionCase>(attentionCase);
  ensureNoopAttentionActorProfilesRegistered();
  final inboxCase = buildTestInboxCase(
    FakeInboxRepository(),
    buildTestBeaconThreadsCase(),
  );
  GetIt.I.registerSingleton<InboxCase>(inboxCase);
  GetIt.I.registerSingleton<InviteAcceptedSetupPort>(
    NoopInviteAcceptedSetupPort(),
  );
  GetIt.I.registerSingleton<RealtimeSyncCase>(sync.case_);
  addTearDown(() {
    if (GetIt.I.isRegistered<InboxCase>()) {
      GetIt.I.unregister<InboxCase>();
    }
    if (GetIt.I.isRegistered<AttentionCase>()) {
      GetIt.I.unregister<AttentionCase>();
    }
    if (GetIt.I.isRegistered<InviteAcceptedSetupPort>()) {
      GetIt.I.unregister<InviteAcceptedSetupPort>();
    }
    if (GetIt.I.isRegistered<RealtimeSyncCase>()) {
      GetIt.I.unregister<RealtimeSyncCase>();
    }
  });
  final logger = Logger('inbox-watching-test');
  if (!GetIt.I.isRegistered<Logger>()) {
    GetIt.I.registerSingleton<Logger>(logger);
  }
  final attention = HomeAttentionCubit(
    attentionCase,
    accounts,
    Logger('inbox-watching-test'),
  );
  unawaited(attention.close());

  await tester.pumpWidget(
    StackRouterScope(
      controller: router,
      stateHash: 0,
      child: MultiBlocProvider(
        providers: [
          BlocProvider<InboxCubit>.value(value: inboxCubit),
          BlocProvider<HomeAttentionCubit>.value(value: attention),
          BlocProvider(create: (_) => HomeTabReselectCubit()),
          BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
          BlocProvider(create: (_) => ScreenCubit.local()),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: const TenturaResponsiveScope(
            child: InboxScreen(),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('InboxState.watching', () {
    test('keeps preference-muted watching rows in the collection', () {
      final state = InboxState(
        items: [_watchingItem('b-muted', 'Muted request')],
        currentUserId: 'viewer',
        status: const StateIsSuccess(),
        projectionLoaded: true,
      );
      expect(state.watching, hasLength(1));
      expect(state.watching.single.beaconId, 'b-muted');
    });

    test('omits blocked or unauthorized rows (not returned by fetch)', () {
      final state = InboxState(
        items: [
          _watchingItem('b-visible', 'Still visible'),
        ],
        currentUserId: 'viewer',
        status: const StateIsSuccess(),
        projectionLoaded: true,
      );
      expect(state.watching.map((e) => e.beaconId), ['b-visible']);
      const withoutBlocked = InboxState(
        items: const [],
        currentUserId: 'viewer',
      );
      expect(withoutBlocked.watching, isEmpty);
    });

    test('excludes the viewer own authored beacons', () {
      final state = InboxState(
        items: [_watchingItem('b-own', 'Own', authorId: 'viewer')],
        currentUserId: 'viewer',
      );
      expect(state.watching, isEmpty);
    });
  });

  testWidgets('overflow opens Watching and shows the count', (tester) async {
    final router = _HarnessRouter();
    await _pumpInboxOverflow(
      tester,
      router: router,
      items: [
        _watchingItem('b1', 'First'),
        _watchingItem('b2', 'Second'),
      ],
    );

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Following (2)'), findsOneWidget);
    await tester.tap(find.text('Following (2)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(router.pushCount, 1);
    expect(router.lastPush, isA<InboxWatchingRoute>());
  });

  testWidgets('highlightBeaconId selects the named row once', (tester) async {
    final items = [
      _watchingItem('b-first', 'First'),
      _watchingItem('b-target', 'Target request'),
      _watchingItem('b-third', 'Third'),
    ];
    final cubit = _TestInboxCubit(
      InboxState(
        items: items,
        status: const StateIsSuccess(),
        projectionLoaded: true,
        currentUserId: 'viewer',
      ),
    );
    unawaited(cubit.close());

    final router = _HarnessRouter();
    await tester.pumpWidget(
      RouterScope(
        controller: router,
        stateHash: 0,
        inheritableObserversBuilder: () => const [],
        child: StackRouterScope(
          controller: router,
          stateHash: 0,
          child: MaterialApp(
            locale: const Locale('en'),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: TenturaResponsiveScope(
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<InboxCubit>.value(value: cubit),
                  BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
                  BlocProvider(create: (_) => ScreenCubit.local()),
                ],
                child: const InboxWatchingScreen(highlightBeaconId: 'b-target'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final tiles = tester.widgetList<InboxWatchlistRow>(
      find.byType(InboxWatchlistRow),
    );
    expect(tiles.where((t) => t.isSelected), hasLength(1));
    expect(tiles.firstWhere((t) => t.isSelected).item.beaconId, 'b-target');
  });

  testWidgets('on a wide window Following is one of the filters of Activity', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final cubit = _TestInboxCubit(
      InboxState(
        items: [_watchingItem('b1', 'First'), _watchingItem('b2', 'Second')],
        status: const StateIsSuccess(),
        projectionLoaded: true,
        currentUserId: 'viewer',
      ),
    );
    unawaited(cubit.close());
    final navigator = registerFakeAppNavigator();
    final router = _HarnessRouter();
    await tester.pumpWidget(
      RouterScope(
        controller: router,
        stateHash: 0,
        inheritableObserversBuilder: () => const [],
        child: StackRouterScope(
          controller: router,
          stateHash: 0,
          child: MaterialApp(
            locale: const Locale('en'),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: TenturaResponsiveScope(
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<InboxCubit>.value(value: cubit),
                  BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
                  BlocProvider(create: (_) => ScreenCubit.local()),
                ],
                child: const InboxWatchingScreen(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final pane = find.byKey(ActivityFilterPane.paneKey);
    Finder row(String label) => find.ancestor(
      of: find.descendant(of: pane, matching: find.text(label)),
      matching: find.byType(TenturaListRow),
    );
    expect(tester.widget<TenturaListRow>(row('Following')).selected, isTrue);
    expect(
      find.descendant(of: row('Following'), matching: find.text('2')),
      findsOneWidget,
    );
    expect(find.byType(BackButtonIcon), findsNothing);
    expect(
      tester.getTopLeft(find.byType(InboxWatchlistRow).first).dx,
      greaterThan(tester.getTopRight(pane).dx),
    );

    // Another archive takes this one's place; the live feed is Home's tab.
    await tester.tap(row('Dismissed'));
    expect(router.replacement, isA<InboxRejectedRoute>());
    await tester.tap(row('History'));
    expect(router.replacement, isA<UpdatesRoute>());
    expect(router.pushCount, 0);
    await tester.tap(row('Current'));
    expect(navigator.intents.map((intent) => intent.method), ['openHomeTab']);
    expect(tester.takeException(), isNull);
  });

  // #485: the archive of requests the viewer dismissed ("Can't help" or
  // "Remove from Activity") must not be called "Declined"; that word belongs
  // to help offers the author declined.
  testWidgets('overflow names the dismissed archive Dismissed, not Declined', (
    tester,
  ) async {
    final router = _HarnessRouter();
    await _pumpInboxOverflow(tester, router: router, items: const []);

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Declined'), findsNothing);
    expect(find.text('Dismissed'), findsOneWidget);
    await tester.tap(find.text('Dismissed'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(router.pushCount, 1);
    expect(router.lastPush, isA<InboxRejectedRoute>());
  });

  testWidgets('dismissed archive screen uses dismissed copy when empty', (
    tester,
  ) async {
    final cubit = _TestInboxCubit(
      const InboxState(
        projectionLoaded: true,
        currentUserId: 'viewer',
      ),
    );
    unawaited(cubit.close());

    final router = _HarnessRouter();
    await tester.pumpWidget(
      RouterScope(
        controller: router,
        stateHash: 0,
        inheritableObserversBuilder: () => const [],
        child: StackRouterScope(
          controller: router,
          stateHash: 0,
          child: MaterialApp(
            locale: const Locale('en'),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: TenturaResponsiveScope(
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<InboxCubit>.value(value: cubit),
                  BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
                  BlocProvider(create: (_) => ScreenCubit.local()),
                ],
                child: const InboxRejectedScreen(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Dismissed'), findsOneWidget);
    expect(
      find.text(
        'Requests and posts you dismissed from Activity land here. You can bring any of them back.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Declined'), findsNothing);
    expect(find.textContaining('declined'), findsNothing);
    expect(find.textContaining('decline'), findsNothing);
  });

  for (final (locale, hint) in [
    (
      const Locale('en'),
      'Choose Follow on a Request to keep up with its updates here without offering help.',
    ),
    (
      const Locale('ru'),
      'Выберите «Следить» на запросе, чтобы видеть здесь его обновления, не предлагая помощь.',
    ),
  ]) {
    testWidgets(
      'Watching empty hint is device-neutral in ${locale.languageCode}',
      (tester) async {
        final cubit = _TestInboxCubit(
          const InboxState(
            projectionLoaded: true,
            currentUserId: 'viewer',
          ),
        );
        unawaited(cubit.close());

        final router = _HarnessRouter();
        await tester.pumpWidget(
          RouterScope(
            controller: router,
            stateHash: 0,
            inheritableObserversBuilder: () => const [],
            child: StackRouterScope(
              controller: router,
              stateHash: 0,
              child: MaterialApp(
                locale: locale,
                theme: TenturaTheme.light(),
                localizationsDelegates: L10n.localizationsDelegates,
                supportedLocales: L10n.supportedLocales,
                home: TenturaResponsiveScope(
                  child: MultiBlocProvider(
                    providers: [
                      BlocProvider<InboxCubit>.value(value: cubit),
                      BlocProvider<ProfileCubit>.value(
                        value: _TestProfileCubit(),
                      ),
                      BlocProvider(create: (_) => ScreenCubit.local()),
                    ],
                    child: const InboxWatchingScreen(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(
          find.descendant(
            of: find.byType(TenturaEmptyState),
            matching: find.text(hint),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  test(
    'ForwardLocationMessage pushes Watching with highlight beacon',
    () async {
      final navigator = registerFakeAppNavigator();

      const message = ForwardLocationMessage(beaconId: 'B-forward');
      message.onPressed.call();
      await Future<void>.delayed(Duration.zero);

      // Reset to Home > Activity, then Watching with the Request highlighted
      // (RootRouter side: root_router_app_navigator_test.dart).
      expect(navigator.intents, [
        const NavIntent('openInboxWatchingFromHome', {'beaconId': 'B-forward'}),
      ]);
    },
  );
}
