import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_summary.dart';
import 'package:tentura/domain/attention/feed_session_registry.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/widget/conversations_navbar_item.dart';
import 'package:tentura/features/home/ui/widget/inbox_navbar_item.dart';
import 'package:tentura/features/home/ui/widget/my_work_navbar_item.dart';
import 'package:tentura/features/inbox/domain/use_case/posts_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

import '../../support/attention_case_factory.dart';
import '../../support/attention_repository_fake_base.dart';
import '../../support/home_navigation_test_support.dart';
import '../../support/posts_case_test_support.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/unread_marker_expectations.dart';
import '../block/support/controllable_block_case.dart';

final class _Accounts implements AttentionAccountPort {
  final _changes = StreamController<String>.broadcast();

  @override
  Stream<String> get currentAccountChanges => _changes.stream;

  void emit(String accountId) => _changes.add(accountId);

  Future<void> close() => _changes.close();
}

final class _Repository extends AttentionRepositoryFake {
  AttentionSurfaceSummary surfaceSummaryValue = const AttentionSurfaceSummary();

  @override
  Future<AttentionSurfaceSummary> surfaceSummary() async => surfaceSummaryValue;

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
  Future<Set<String>> unreadForBeacons(Set<String> beaconIds) async => const {};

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

Future<void> _settle(WidgetTester tester, [int pumps = 24]) async {
  for (var i = 0; i < pumps; i++) {
    await tester.pump();
  }
}

Future<HomeAttentionCubit> _bootHome({
  required _Accounts accounts,
  required _Repository repository,
  required WidgetTester tester,
}) async {
  final sync = buildTestRealtimeSync();
  addTearDown(sync.port.dispose);
  final attention = buildAttentionCase(
    repository: repository,
    accounts: accounts,
    realtimeSyncCase: sync.case_,
    blockCase: noopBlockCase(),
    feedSessions: FeedSessionRegistry(),
    logger: Logger('my-work-navbar-item-test'),
  );
  addTearDown(attention.dispose);
  final home = HomeAttentionCubit(
    attention,
    accounts,
    Logger('my-work-navbar-item-test'),
  );
  accounts.emit('U1');
  await _settle(tester);
  return home;
}

Future<void> _pumpNavItem(
  WidgetTester tester,
  HomeAttentionCubit home, {
  bool selected = false,
  ThemeData? theme,
  bool includeSiblings = false,
}) async {
  await tester.pumpWidget(
    BlocProvider<HomeAttentionCubit>.value(
      value: home,
      child: MaterialApp(
        locale: const Locale('en'),
        theme: theme ?? TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Row(
            children: [
              MyWorkNavbarItem(selected: selected),
              if (includeSiblings) ...[
                const InboxNavbarItem(),
                const ConversationsNavbarItem(),
              ],
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

String? _badgeLabelText(WidgetTester tester) {
  final badge = tester.widget<Badge>(
    find.byKey(MyWorkNavbarItem.countKey),
  );
  final label = badge.label;
  if (label is Text) return label.data;
  return null;
}

void main() {
  late _Accounts accounts;
  late _Repository repository;

  setUp(() {
    accounts = _Accounts();
    repository = _Repository();
  });

  tearDown(() async {
    await accounts.close();
  });

  for (final theme in unreadMarkerThemes) {
    testWidgets(
      'Requests navigation paints decisions and unread in their own colors in ${theme.brightness.name}',
      (tester) async {
        repository.surfaceSummaryValue = const AttentionSurfaceSummary(
          myDeskCount: 4,
          myDeskDot: true,
          forYouDot: true,
        );
        final home = await _bootHome(
          accounts: accounts,
          repository: repository,
          tester: tester,
        );
        addTearDown(home.close);
        final sync = buildTestRealtimeSync();
        addTearDown(sync.port.dispose);
        final posts = buildTestPostsCase(
          NavTestPosts()..unreadCount = 2,
          sync.case_,
        );
        GetIt.I.registerSingleton<PostsCase>(posts);
        addTearDown(() => GetIt.I.unregister<PostsCase>());
        await posts.myPosts();
        await _pumpNavItem(tester, home, theme: theme, includeSiblings: true);
        final count = find.byKey(MyWorkNavbarItem.countKey);
        final scheme = theme.colorScheme;
        expect(
          (
            paintedMarkerFill(tester, count),
            paintedMarkerLabel(tester, count, '4'),
          ),
          (scheme.tertiary, scheme.onTertiary),
        );
        final activity = find.descendant(
          of: find.byType(InboxNavbarItem),
          matching: find.byType(Badge),
        );
        final post = find.descendant(
          of: find.byType(ConversationsNavbarItem),
          matching: find.byType(Badge),
        );
        final unreadFill = paintedMarkerFill(tester, activity);
        expect(paintedMarkerFill(tester, post), unreadFill);
        expect(unreadFill, isNot(scheme.tertiary));
        expect(paintedMarkerFill(tester, requestsDot), unreadFill);
      },
    );
  }

  testWidgets('shows numeric badge for live obligations', (tester) async {
    // CHANGES IN U18c: the legacy `needsYouTotal: 9` that stood beside this
    // is retired — a widget cannot read it any more because it does not
    // exist, which is a stronger guarantee than the differing values were.
    repository.surfaceSummaryValue = const AttentionSurfaceSummary(
      myDeskCount: 4,
    );
    final home = await _bootHome(
      accounts: accounts,
      repository: repository,
      tester: tester,
    );
    home.setActiveHomeTab(HomeTab.inbox);
    await _pumpNavItem(tester, home);

    expect(find.byType(Badge), findsOneWidget);
    expect(_badgeLabelText(tester), '4');
    expect(find.byKey(MyWorkNavbarItem.dotKey), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    unawaited(home.close());
  });

  testWidgets('keeps numeric badge on the active My Work tab', (tester) async {
    repository.surfaceSummaryValue = const AttentionSurfaceSummary(
      myDeskCount: 2,
    );
    final home = await _bootHome(
      accounts: accounts,
      repository: repository,
      tester: tester,
    );
    home.setActiveHomeTab(HomeTab.work);
    await _pumpNavItem(tester, home, selected: true);

    expect(find.byType(Badge), findsOneWidget);
    expect(_badgeLabelText(tester), '2');
    await tester.pumpWidget(const SizedBox.shrink());
    unawaited(home.close());
  });

  for (final selected in [true, false]) {
    testWidgets(
      'Requests navigation distinguishes all four marker states when '
      '${selected ? 'selected' : 'unselected'}',
      (tester) async {
        for (final (count, unread) in [
          (0, false),
          (4, false),
          (0, true),
          (2, true),
        ]) {
          final scenarioAccounts = _Accounts();
          addTearDown(scenarioAccounts.close);
          final scenarioRepository = _Repository()
            ..surfaceSummaryValue = AttentionSurfaceSummary(
              myDeskCount: count,
              myDeskDot: unread,
            );
          final home = await _bootHome(
            accounts: scenarioAccounts,
            repository: scenarioRepository,
            tester: tester,
          );
          addTearDown(home.close);
          home.setActiveHomeTab(selected ? HomeTab.work : HomeTab.inbox);
          await _pumpNavItem(tester, home, selected: selected);

          expect(find.text('0'), findsNothing);
          expect(
            requestsMarkers(tester),
            showsRequestsMarkers(count: count, unread: unread),
          );
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );
  }

  /// RETIRED IN U18c — 'the number is my desk.count, not the legacy
  /// needsYouTotal' stood here. It gave `myWorkUnreadTotal` / `needsYouTotal`
  /// a value of 7 and `myDeskCount` 0, and asserted the badge followed the
  /// §6 field. Both legacy fields are gone from the entity, so the widget
  /// cannot read them and the assertion has nothing left to say; what
  /// remained of the case — a zero count renders no number — is 'shows no
  /// badge when obligation count is zero' below. A retirement, not an
  /// assertion removed.
  testWidgets('the count alone raises the number', (tester) async {
    repository.surfaceSummaryValue = const AttentionSurfaceSummary(
      myDeskCount: 7,
    );
    final home = await _bootHome(
      accounts: accounts,
      repository: repository,
      tester: tester,
    );
    home.setActiveHomeTab(HomeTab.work);
    await _pumpNavItem(tester, home);

    expect(find.byKey(MyWorkNavbarItem.countKey), findsOneWidget);
    expect(_badgeLabelText(tester), '7');
    await tester.pumpWidget(const SizedBox.shrink());
    unawaited(home.close());
  });

  testWidgets('shows the dot alone when nothing is owed', (tester) async {
    // CHANGES IN U15R-d: §6 `my desk.dot` is its own field.
    // CHANGES IN U15R-e: the number is `my desk.count`, zero here.
    repository.surfaceSummaryValue = const AttentionSurfaceSummary(
      myDeskDot: true,
    );
    final home = await _bootHome(
      accounts: accounts,
      repository: repository,
      tester: tester,
    );
    await _pumpNavItem(tester, home);

    expect(find.byKey(MyWorkNavbarItem.dotKey), findsOneWidget);
    expect(find.byKey(MyWorkNavbarItem.countKey), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    unawaited(home.close());
  });

  testWidgets('shows no badge when obligation count is zero', (tester) async {
    final home = await _bootHome(
      accounts: accounts,
      repository: repository,
      tester: tester,
    );
    await _pumpNavItem(tester, home);

    expect(find.byType(Badge), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    unawaited(home.close());
  });
}
