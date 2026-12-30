import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_summary.dart';
import 'package:tentura/domain/attention/feed_session_registry.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/widget/conversations_navbar_item.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/home/ui/widget/home_nav_destinations.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura/features/home/ui/widget/inbox_navbar_item.dart';
import 'package:tentura/features/home/ui/widget/my_work_navbar_item.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/domain/port/posts_repository_port.dart';
import 'package:tentura/features/inbox/domain/use_case/posts_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/attention_case_factory.dart';
import '../../support/attention_repository_fake_base.dart';
import '../../support/home_navigation_test_support.dart';
import '../../support/phone_surface.dart';
import '../../support/posts_case_test_support.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../block/support/controllable_block_case.dart';
import '../../support/unread_marker_expectations.dart';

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

final class _Posts implements PostsRepositoryPort {
  @override
  Future<List<PostSummary>> myPosts() async => [
    PostSummary(
      id: 'B1',
      authorId: 'Uauthor',
      authorName: 'Author',
      lastActivityAt: DateTime.utc(2026, 10, 2),
      unreadCount: 2,
    ),
  ];

  @override
  Future<PostSummary?> postSummary(String id) async => null;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 24; i++) {
    await tester.pump();
  }
}

Future<HomeAttentionCubit> _bootHome(
  WidgetTester tester,
  _Accounts accounts,
  _Repository repository,
) async {
  final sync = buildTestRealtimeSync();
  addTearDown(sync.port.dispose);
  final attention = buildAttentionCase(
    repository: repository,
    accounts: accounts,
    realtimeSyncCase: sync.case_,
    blockCase: noopBlockCase(),
    feedSessions: FeedSessionRegistry(),
    logger: Logger('nav-unread-dot-position-test'),
  );
  addTearDown(attention.dispose);
  final home = HomeAttentionCubit(
    attention,
    accounts,
    Logger('nav-unread-dot-position-test'),
  );
  accounts.emit('U1');
  await _settle(tester);
  return home;
}

Future<void> _pumpWithHome(
  WidgetTester tester,
  HomeAttentionCubit home,
  Widget child,
) async {
  await tester.pumpWidget(
    BlocProvider<HomeAttentionCubit>.value(
      value: home,
      child: MaterialApp(
        locale: const Locale('en'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(body: Center(child: child)),
      ),
    ),
  );
  await tester.pump();
}

/// The alignment a [Badge] actually draws with: its own, else the theme's,
/// else Material's default (top-end).
AlignmentGeometry _effectiveAlignment(WidgetTester tester, Finder badge) {
  final widget = tester.widget<Badge>(badge);
  return widget.alignment ??
      BadgeTheme.of(tester.element(badge)).alignment ??
      AlignmentDirectional.topEnd;
}

void registerHomeNavigationDotContrast() {
  for (final theme in unreadMarkerThemes) {
    for (final desktop in [false, true]) {
      for (final (tab, item) in [
        (HomeTab.work, MyWorkNavbarItem),
        (HomeTab.inbox, InboxNavbarItem),
        (HomeTab.conversations, ConversationsNavbarItem),
      ]) {
        for (final selected in [true, false]) {
          testWidgets(
            'Unread marker: ${tab.name} ${selected ? 'selected' : 'unselected'} dot contrasts with the ${desktop ? 'rail' : 'bottom bar'} and selection in ${theme.brightness.name}',
            (tester) async {
              if (desktop) {
                await tester.binding.setSurfaceSize(const Size(1280, 800));
                addTearDown(() => tester.binding.setSurfaceSize(null));
              } else {
                await usePhoneSurface(tester);
              }
              final accounts = _Accounts();
              addTearDown(accounts.close);
              final repository = _Repository()
                ..surfaceSummaryValue = const AttentionSurfaceSummary(
                  myDeskDot: true,
                  forYouDot: true,
                );
              final home = await _bootHome(tester, accounts, repository);
              addTearDown(home.close);
              final sync = buildTestRealtimeSync();
              addTearDown(sync.port.dispose);
              final postsCase = buildTestPostsCase(_Posts(), sync.case_);
              GetIt.I.registerSingleton<PostsCase>(postsCase);
              addTearDown(() => GetIt.I.unregister<PostsCase>());
              await tester.runAsync(postsCase.myPosts);
              final selectedIndex = HomeTabSpec.forTab(
                selected ? tab : HomeTab.constellation,
              ).index;
              await tester.pumpWidget(
                BlocProvider.value(
                  value: home,
                  child: MaterialApp(
                    theme: theme,
                    locale: const Locale('ru'),
                    localizationsDelegates: L10n.localizationsDelegates,
                    supportedLocales: L10n.supportedLocales,
                    home: Builder(
                      builder: (context) => desktop
                          ? Scaffold(
                              body: HomeRailLayout(
                                selectedTabIndex: selectedIndex,
                                onTabSelected: (_) {},
                                child: const SizedBox.expand(),
                              ),
                            )
                          : Scaffold(
                              bottomNavigationBar: HomeBottomNavigationBar(
                                selectedIndex: HomeTabSpec.destinationIndexFor(
                                  selectedIndex,
                                ),
                                onDestinationSelected: (_) {},
                                destinations: [
                                  for (final d in homeNavDestinations(
                                    L10n.of(context)!,
                                  ))
                                    HomeNavDestination(
                                      icon: d.icon,
                                      selectedIcon: d.selectedIcon,
                                      label: d.label,
                                    ),
                                ],
                              ),
                            ),
                    ),
                  ),
                ),
              );
              await tester.pumpAndSettle();
              final nav = find.byType(
                desktop ? NavigationRail : HomeBottomNavigationBar,
              );
              final icon = find.descendant(
                of: nav,
                matching: find.byType(item),
              );
              final badge = find.descendant(
                of: icon,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is TenturaUnreadDot ||
                      widget is Badge && widget.label == null,
                ),
              );
              final tt = tester.element(badge).tt;
              final backdrop = desktop ? tt.frame : tt.navSurface;
              expectUnreadMarker(
                tester,
                badge,
                surfaces: [
                  backdrop,
                  theme.colorScheme.secondaryContainer,
                ],
              );
              expect(tester.takeException(), isNull);
            },
          );
        }
      }
    }
  }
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

  group('Component styling', () {
    testWidgets(
      'Requests nav marks the server’s decision count with attention colors',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        final sent = <WireSent>[];
        final sync = buildTestRealtimeSync();
        addTearDown(sync.port.dispose);
        late HomeAttentionCubit home;
        await tester.runAsync(
          () => withRemoteWire(
            {
              'AttentionSurfaceSummary': {
                '__typename': 'query_root',
                'attentionSurfaceSummary': {
                  '__typename': 'v2_AttentionSurfaceSummary',
                  'myDeskCount': 4,
                  'myDeskDot': false,
                  'forYouDot': false,
                  'forYouSweepEligible': false,
                  'forYouReceiptSweepEligible': false,
                  'unreadTotal': 0,
                  'needsYouTotal': 4,
                },
              },
            },
            sent,
            (remote) async {
              final attention = buildAttentionCase(
                repository: AttentionRepository(remote),
                accounts: accounts,
                realtimeSyncCase: sync.case_,
              );
              addTearDown(attention.dispose);
              home = HomeAttentionCubit(
                attention,
                accounts,
                Logger('requests-nav'),
              );
              addTearDown(home.close);
              final countLoaded = home.stream.firstWhere(
                (state) => state.surfaceMyDeskCount == 4,
              );
              accounts.emit('Uviewer000001');
              await countLoaded.timeout(const Duration(seconds: 5));
            },
          ),
        );
        expect(
          sent.map((request) => request.operationName),
          contains('AttentionSurfaceSummary'),
        );

        await tester.pumpWidget(
          BlocProvider.value(
            value: home,
            child: MaterialApp(
              theme: TenturaTheme.light(),
              locale: const Locale('ru'),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: Builder(
                builder: (context) => Scaffold(
                  bottomNavigationBar: HomeBottomNavigationBar(
                    selectedIndex: 0,
                    onDestinationSelected: (_) {},
                    destinations: [
                      for (final destination in homeNavDestinations(
                        L10n.of(context)!,
                      ))
                        HomeNavDestination(
                          icon: destination.icon,
                          selectedIcon: destination.selectedIcon,
                          label: destination.label,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final badge = find.descendant(
          of: find.byType(MyWorkNavbarItem),
          matching: find.byType(Badge),
        );
        final label = find.descendant(of: badge, matching: find.text('4'));
        expect(label, findsOneWidget);
        final scheme = Theme.of(tester.element(badge)).colorScheme;
        final pill = find.descendant(
          of: badge,
          matching: find.byType(DecoratedBox),
        );
        final decoration =
            tester.widget<DecoratedBox>(pill).decoration as ShapeDecoration;
        expect(decoration.color, scheme.tertiary);
        expect(
          DefaultTextStyle.of(tester.element(label)).style.color,
          scheme.onTertiary,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('unread dot alignment', () {
    testWidgets('My Work draws the unread dot top-end', (tester) async {
      repository.surfaceSummaryValue = const AttentionSurfaceSummary(
        myDeskDot: true,
      );
      final home = await _bootHome(tester, accounts, repository);
      await _pumpWithHome(tester, home, const MyWorkNavbarItem());

      expect(find.byKey(MyWorkNavbarItem.dotKey), findsOneWidget);
      expect(find.byKey(MyWorkNavbarItem.countKey), findsNothing);
      expect(
        _effectiveAlignment(tester, find.byKey(MyWorkNavbarItem.dotKey)),
        AlignmentDirectional.topEnd,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      unawaited(home.close());
    });

    testWidgets('Activity draws the unread dot top-end', (tester) async {
      repository.surfaceSummaryValue = const AttentionSurfaceSummary(
        forYouDot: true,
      );
      final home = await _bootHome(tester, accounts, repository);
      await _pumpWithHome(tester, home, const InboxNavbarItem());

      expect(find.byType(Badge), findsOneWidget);
      expect(
        _effectiveAlignment(tester, find.byType(Badge)),
        AlignmentDirectional.topEnd,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      unawaited(home.close());
    });

    testWidgets('Posts draws the unread dot top-end', (tester) async {
      final repo = _Posts();
      final sync = buildTestRealtimeSync();
      final postsCase = buildTestPostsCase(
        repo,
        sync.case_,
      );
      GetIt.I.registerSingleton<PostsCase>(postsCase);
      addTearDown(() async {
        await GetIt.I.reset();
        await sync.port.dispose();
      });
      await tester.runAsync(postsCase.myPosts);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: const Scaffold(
            body: Center(child: ConversationsNavbarItem()),
          ),
        ),
      );

      expect(find.byType(Badge), findsOneWidget);
      expect(
        _effectiveAlignment(tester, find.byType(Badge)),
        AlignmentDirectional.topEnd,
      );
    });
  });

  group('Requests navigation', () {
    for (final (layout, size) in [
      ('bottom bar', kPhoneSurface),
      ('compact rail', const Size(760, 800)),
      ('expanded rail', const Size(1280, 800)),
    ]) {
      final rail = size != kPhoneSurface;
      Future<void> sizeWindow(WidgetTester tester) async {
        if (rail) {
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
        } else {
          await usePhoneSurface(tester);
        }
      }

      for (final (locale, obligation, unread, anyObligationCount) in [
        (
          const Locale('en'),
          '3 obligations',
          'New activity',
          RegExp(r'\d+ obligations?'),
        ),
        (
          const Locale('ru'),
          '3 обязательства',
          'Новая активность',
          RegExp(r'\d+ обязательств[ао]?'),
        ),
      ]) {
        for (final selected in [true, false]) {
          testWidgets(
            '$layout announces each visible marker once in ${locale.languageCode} '
            'when ${selected ? 'selected' : 'unselected'}',
            (tester) async {
              await sizeWindow(tester);
              for (final (count, dot) in [
                (0, false),
                (3, false),
                (0, true),
                (3, true),
              ]) {
                final scenarioAccounts = _Accounts();
                addTearDown(scenarioAccounts.close);
                final scenarioRepository = _Repository()
                  ..surfaceSummaryValue = AttentionSurfaceSummary(
                    myDeskCount: count,
                    myDeskDot: dot,
                  );
                final home = await _bootHome(
                  tester,
                  scenarioAccounts,
                  scenarioRepository,
                );
                addTearDown(home.close);
                await pumpHomeNavigation(
                  tester,
                  home,
                  active: selected ? HomeTab.work : HomeTab.inbox,
                  rail: rail,
                  locale: locale,
                );
                final labels = tester.semantics
                    .simulatedAccessibilityTraversal()
                    .map((node) => node.label)
                    .toList();
                final mentions = labels.where(
                  (label) =>
                      anyObligationCount.hasMatch(label) ||
                      label.contains(unread),
                );
                final expected = [if (count > 0) obligation, if (dot) unread];
                if (expected.isEmpty) {
                  expect(mentions, isEmpty);
                } else {
                  expect(mentions, hasLength(1));
                  expect(mentions.single, contains(expected.join(', ')));
                  expect(
                    anyObligationCount.allMatches(mentions.single),
                    hasLength(count > 0 ? 1 : 0),
                  );
                  expect(
                    RegExp(RegExp.escape(unread)).allMatches(mentions.single),
                    hasLength(dot ? 1 : 0),
                  );
                }
                expect(
                  requestsMarkers(tester),
                  showsRequestsMarkers(count: count, unread: dot),
                );
                if (count == 0 && dot) {
                  final marker = tester.getCenter(
                    paintedMarkerDecoration(tester, requestsDot),
                  );
                  final glyph = tester.getCenter(
                    find.byIcon(selected ? Icons.work : Icons.work_outline),
                  );
                  expect(marker.dx, greaterThan(glyph.dx));
                  expect(marker.dy, lessThan(glyph.dy));
                }
                await tester.pumpWidget(const SizedBox.shrink());
              }
            },
          );
        }
      }

      for (final count in [2, 12, 128]) {
        testWidgets(
          '$layout paints $count and the dot separately without clipping in Russian',
          (
            tester,
          ) async {
            await sizeWindow(tester);
            repository.surfaceSummaryValue = AttentionSurfaceSummary(
              myDeskCount: count,
              myDeskDot: true,
            );
            final home = await _bootHome(tester, accounts, repository);
            addTearDown(home.close);
            await pumpHomeNavigation(
              tester,
              home,
              rail: rail,
              locale: const Locale('ru'),
              textScale: 1.3,
            );
            expect(tester.takeException(), isNull);
            final destination = homeNavDestinationContaining(
              find.byType(MyWorkNavbarItem),
            );
            final destinationBounds = tester.getRect(destination);
            final number = find.descendant(
              of: requestsCount,
              matching: find.text('$count'),
            );
            expect(number, findsOneWidget);
            final paragraph = tester.renderObject<RenderParagraph>(number);
            expect(paragraph.didExceedMaxLines, isFalse);
            expect(
              paragraph.size.width + 0.01,
              greaterThanOrEqualTo(
                paragraph.getMaxIntrinsicWidth(double.infinity),
              ),
              reason: 'The full number fits on one line',
            );
            final pill = paintedMarkerDecoration(tester, requestsCount);
            final pillBounds = tester.getRect(pill);
            _expectInside(tester.getRect(number), pillBounds);
            final title = find.descendant(
              of: destination,
              matching: find.text(lookupL10n(const Locale('ru')).myWork),
            );
            expect(title, findsOneWidget);
            final titleRender = tester.renderObject<RenderParagraph>(title);
            final titleTransform = titleRender.getTransformTo(null);
            final titleBounds = titleRender
                .getBoxesForSelection(
                  TextSelection(
                    baseOffset: 0,
                    extentOffset: titleRender.text.toPlainText().length,
                  ),
                )
                .map(
                  (box) =>
                      MatrixUtils.transformRect(titleTransform, box.toRect()),
                )
                .toList();
            expect(titleBounds, isNotEmpty);
            void expectMarkerFits(Finder marker, Rect bounds) {
              _expectInside(bounds, destinationBounds);
              _expectInsideAncestorClips(tester.renderObject(marker), bounds);
              expect(titleBounds.any(bounds.overlaps), isFalse);
            }

            expectMarkerFits(pill, pillBounds);

            final dot = paintedMarkerDecoration(tester, requestsDot);
            final dotBounds = tester.getRect(dot);
            expect(pillBounds.overlaps(dotBounds), isFalse);
            expectMarkerFits(dot, dotBounds);
          },
        );
      }
    }
  });
}

void _expectInside(Rect inner, Rect outer) {
  expect(inner.isEmpty, isFalse);
  expect(outer.inflate(0.01).intersect(inner), inner);
}

void _expectInsideAncestorClips(RenderObject marker, Rect bounds) {
  var child = marker;
  for (var parent = child.parent; parent != null; parent = child.parent) {
    final clip = parent.describeApproximatePaintClip(child);
    if (clip != null) {
      _expectInside(
        bounds,
        MatrixUtils.transformRect(parent.getTransformTo(null), clip),
      );
    }
    child = parent;
  }
}
