// Conversations is a Home destination of its own: the viewer's Posts, with
// each Post opening above the feed at every width. Activity keeps
// only «Для вас», with no tabs. These tests run the real screens.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/entity/attention_summary.dart';
import 'package:tentura/domain/attention/feed_session_registry.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/help_offer_event.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/domain/port/posts_repository_port.dart';
import 'package:tentura/features/inbox/domain/use_case/inbox_case.dart';
import 'package:tentura/features/inbox/domain/use_case/posts_case.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_cubit.dart';
import 'package:tentura/features/home/ui/widget/conversations_navbar_item.dart';
import 'package:tentura/features/inbox/ui/bloc/posts_cubit.dart';
import 'package:tentura/features/inbox/ui/screen/conversations_screen.dart';
import 'package:tentura/features/inbox/ui/screen/inbox_screen.dart';
import 'package:tentura/features/inbox/ui/widget/activity_filter_pane.dart';
import 'package:tentura/features/inbox/ui/widget/activity_stream_view.dart';
import 'package:tentura/features/inbox/ui/widget/post_feed_card.dart';
import 'package:tentura/features/inbox/ui/widget/posts_tab_view.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/effect/ui_effect.dart';

import '../../support/compact_account_chrome.dart';
import '../../support/post_feed_finders.dart';
import '../../support/attention_case_factory.dart';
import '../../support/attention_repository_fake_base.dart';
import '../../support/noop_attention_actor_profiles.dart';
import '../../support/root_title_expectations.dart';
import '../../support/typography_expectations.dart';
import '../../support/test_realtime_sync.dart';
import '../block/support/controllable_block_case.dart';
import '../updates/support/noop_invite_setup_port.dart';
import 'inbox_case_test.dart'
    show FakeInboxRepository, buildTestBeaconThreadsCase, buildTestInboxCase;
import 'posts_tab_wire_test_support.dart';

late RecordingPostsTabRouter _router;

class _TestInboxCubit extends Cubit<InboxState> implements InboxCubit {
  _TestInboxCubit(super.initial);

  @override
  void clearPendingMovedNudge() {}

  @override
  Future<bool> fetch({bool showLoading = true, bool showError = true}) async =>
      true;

  @override
  Future<void> setWatching(String beaconId) async {}

  @override
  Future<void> stopWatching(String beaconId) async {}

  @override
  void Function() takeOut(String beaconId) => () {};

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
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);

  @override
  bool get isClosed => false;

  @override
  Future<void> close() async {}
}

class _Accounts implements AttentionAccountPort {
  final _changes = StreamController<String>.broadcast();

  @override
  Stream<String> get currentAccountChanges => _changes.stream;

  void emit(String accountId) => _changes.add(accountId);

  Future<void> close() => _changes.close();
}

final class _ForwardRepo implements ForwardRepository {
  final _helpOfferChanges = StreamController<HelpOfferEvent>.broadcast();
  final _forwardChanges = StreamController<String>.broadcast();
  final _forwardCommandCompleted = StreamController<String>.broadcast();

  @override
  Stream<HelpOfferEvent> get helpOfferChanges => _helpOfferChanges.stream;

  @override
  Stream<String> get forwardChanges => _forwardChanges.stream;

  @override
  Stream<String> get forwardCommandCompleted => _forwardCommandCompleted.stream;

  @override
  Future<void> dispose() async {
    await _helpOfferChanges.close();
    await _forwardChanges.close();
    await _forwardCommandCompleted.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AttentionRepo extends AttentionRepositoryFake {
  _AttentionRepo(this.items);

  final List<AttentionReceipt> items;

  @override
  Future<AttentionFeed> fetch({
    required AttentionView view,
    String? cursor,
    String? search,
    int limit = 50,
    AttentionSurface? surface,
  }) async => AttentionFeed(
    summary: const AttentionSummary(),
    page: AttentionFeedPage(items: items),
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

final class _PostsRepository implements PostsRepositoryPort {
  _PostsRepository(this.posts);

  List<PostSummary> posts;

  @override
  Future<List<PostSummary>> myPosts() async => posts;

  @override
  Future<PostSummary?> postSummary(String id) async =>
      posts.where((p) => p.id == id).firstOrNull;
}

PostSummary _unreadPost(String id, {int unreadCount = 4}) => PostSummary(
  id: id,
  authorId: 'U$id',
  authorName: 'Анна',
  rootExcerpt: 'Посоветуйте стоматолога в центре',
  lastActivityAt: DateTime.now().toUtc(),
  unreadCount: unreadCount,
);

late HomeTabReselectCubit _reselect;
late _PostsRepository _postsRepository;
late TestRealtimeSyncPort _syncPort;

Future<void> _pumpInbox(
  WidgetTester tester, {
  List<PostSummary> posts = const [],
  List<AttentionReceipt> activity = const [],
  Size logicalSize = const Size(800, 800),
  Locale locale = const Locale('ru'),
  bool conversations = true,
}) async {
  tester.view.physicalSize = logicalSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final accounts = _Accounts();
  final sync = buildTestRealtimeSync();
  _syncPort = sync.port;
  final attention = buildAttentionCase(
    repository: _AttentionRepo(activity),
    accounts: accounts,
    realtimeSyncCase: sync.case_,
    blockCase: noopBlockCase(),
    feedSessions: FeedSessionRegistry(),
    logger: Logger('inbox-conversations-tab-test'),
  );
  accounts.emit('viewer');
  for (var i = 0; i < 12; i++) {
    await Future<void>.microtask(() {});
  }

  final inboxCase = buildTestInboxCase(
    FakeInboxRepository()..openForwardsCount = 0,
    buildTestBeaconThreadsCase(),
    forwardRepository: _ForwardRepo(),
  );
  _postsRepository = _PostsRepository(posts);
  final postsCase = PostsCase(
    _postsRepository,
    sync.case_,
  );

  if (GetIt.I.isRegistered<AttentionCase>()) {
    GetIt.I.unregister<AttentionCase>();
  }
  GetIt.I.registerSingleton<AttentionCase>(attention);
  ensureNoopAttentionActorProfilesRegistered();
  GetIt.I.registerSingleton(inboxCase);
  GetIt.I.registerSingleton<PostsCase>(postsCase);
  GetIt.I.registerSingleton<InviteAcceptedSetupPort>(
    NoopInviteAcceptedSetupPort(),
  );
  GetIt.I.registerSingleton<RealtimeSyncCase>(sync.case_);
  if (!GetIt.I.isRegistered<Logger>()) {
    GetIt.I.registerSingleton<Logger>(Logger('inbox-conversations-tab-test'));
  }
  addTearDown(() async {
    await attention.dispose();
    await accounts.close();
    await sync.port.dispose();
    for (final unregister in <void Function()>[
      () => GetIt.I.unregister<AttentionCase>(),
      () => GetIt.I.unregister<InboxCase>(),
      () => GetIt.I.unregister<PostsCase>(),
      () => GetIt.I.unregister<InviteAcceptedSetupPort>(),
      () => GetIt.I.unregister<RealtimeSyncCase>(),
      () => GetIt.I.unregister<Logger>(),
    ]) {
      try {
        unregister();
      } on Object {
        // Not registered by this harness run.
      }
    }
  });

  final inboxCubit = _TestInboxCubit(
    const InboxState(status: StateIsSuccess(), projectionLoaded: true),
  );
  final homeAttention = HomeAttentionCubit(
    attention,
    accounts,
    Logger('inbox-conversations-tab-test'),
  );
  _reselect = HomeTabReselectCubit();
  _router = RecordingPostsTabRouter();

  await tester.pumpWidget(
    StackRouterScope(
      controller: _router,
      stateHash: 0,
      child: MultiBlocProvider(
        providers: [
          BlocProvider<InboxCubit>.value(value: inboxCubit),
          BlocProvider<HomeAttentionCubit>.value(value: homeAttention),
          BlocProvider<HomeTabReselectCubit>.value(value: _reselect),
          BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
          BlocProvider(create: (_) => ScreenCubit.local()),
          BlocProvider(create: (_) => PostsCubit(postsCase: postsCase)),
        ],
        child: MaterialApp(
          locale: locale,
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MediaQuery(
            data: MediaQueryData.fromView(
              tester.view,
            ).copyWith(size: logicalSize),
            child: TenturaResponsiveScope(
              child: conversations
                  ? const ConversationsScreen()
                  : const InboxScreen(),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void _emitPostsChange() => _syncPort.emitChange(
  const RealtimeEntityChange(
    kind: RealtimeEntityKind.beacon,
    aggregateId: 'Pa',
    source: RealtimeChangeSource.serverInvalidation,
    operation: RealtimeOperation.update,
  ),
);

Finder get _postsToolbarAction => find.descendant(
  of: find.byType(TenturaTopBar),
  matching: find.byType(IconButton),
);

void _expectOnScreen(WidgetTester tester, Finder target, Size viewport) {
  expect(target.hitTestable(), findsOneWidget);
  final bounds = tester.getRect(target);
  expect(bounds.left, greaterThanOrEqualTo(0));
  expect(bounds.top, greaterThanOrEqualTo(0));
  expect(bounds.right, lessThanOrEqualTo(viewport.width));
  expect(bounds.bottom, lessThanOrEqualTo(viewport.height));
}

Future<String> _openAndCloseFreshComposer(
  WidgetTester tester,
  PostsTabHarness h,
  Finder action,
  Size viewport, {
  bool fromRail = false,
}) async {
  _expectOnScreen(tester, action, viewport);
  final before = h.pushedRoutes.length;
  h.effects.clear();
  await tester.tap(action);
  await settlePostsTab(tester);

  if (fromRail) {
    expect(h.navigator.named('createPost').single.args, isEmpty);
  } else {
    expect(h.effects.emitted.whereType<NavigatePush>().map((e) => e.path), [
      kPathPostNew,
    ]);
  }
  expect(h.pushedRoutes.skip(before), [isA<PageRoute<dynamic>>()]);
  expect(find.byType(MenuItemButton).hitTestable(), findsNothing);
  final composer = find.byType(PostCreateScreen);
  expect(composer, findsOneWidget);
  final heading = find.descendant(
    of: composer,
    matching: find.descendant(
      of: find.byType(TenturaTopBar),
      matching: find.byType(Text),
    ),
  );
  _expectOnScreen(tester, heading, viewport);
  expect(
    tester.renderObject<RenderParagraph>(heading).didExceedMaxLines,
    isFalse,
  );
  final title = tester.widget<Text>(heading).data!;
  final editor = find.byKey(PostCreateScreen.textFieldKey);
  expect(tester.widget<TextField>(editor).controller!.text, isEmpty);
  expect(tester.takeException(), isNull);

  await tester.tap(
    find.descendant(of: composer, matching: find.byIcon(Icons.close)),
  );
  await settlePostsTab(tester);
  expect(composer, findsNothing);
  expect(find.byType(ConversationsScreen), findsOneWidget);
  expect(
    h.pushedRoutes.skip(before),
    [isA<PageRoute<dynamic>>()],
    reason: 'Opening and closing an untouched composer never shows an overlay',
  );
  expect(tester.takeException(), isNull);
  return title;
}

void main() {
  group('Direct Posts composition', () {
    for (final viewport in [
      ...postsTabViewports,
      (name: 'desktop 1440×900', size: const Size(1440, 900)),
    ]) {
      for (final (language, action, posts, active, mine, scale) in [
        ('en', 'New chat', 'Posts', 'Active', 'Mine', 1.0),
        ('ru', 'Новый чат', 'Посты', 'Активные', 'Мои', 1.3),
      ]) {
        final locale = Locale(language);
        final size = viewport.size;
        final desktop = size.width >= 1024;
        testWidgets(
          'the creation shortcut opens an empty composer and returns to the same '
          'authored Posts at ${viewport.name} ($language)',
          (tester) async {
            await tester.runAsync(loadBundledBodyFont);
            final now = DateTime.now().toUtc();
            final authored = language == 'ru'
                ? ['Нужен насос', 'Кофе в субботу?']
                : ['Need a pump', 'Coffee on Saturday?'];
            final received = language == 'ru'
                ? 'Где купить хлеб?'
                : 'Know a good bakery?';
            await withPostsTab(
              tester,
              size: size,
              locale: locale,
              textScale: scale,
              withHomeRail: true,
              wire: PostsTabWire([
                for (final (i, excerpt) in [received, ...authored].indexed)
                  myPostsWireRow(
                    id: 'Bvisiblepost$i',
                    excerpt: excerpt,
                    isAuthor: authored.contains(excerpt),
                    lastActivityAt: now.subtract(Duration(minutes: i)),
                    expiresAt: now.add(const Duration(hours: 18)),
                  ),
              ]),
              body: (h) async {
                final heading = desktop
                    ? find.byKey(PostsFilterPane.paneKey)
                    : find.byType(PostsTabView);
                expect(
                  find.descendant(of: heading, matching: find.text(posts)),
                  findsOneWidget,
                );
                expect(postRowWith(received), findsOneWidget);
                await pickPostsFilter(tester, current: active, next: mine);
                void expectAuthoredRows() {
                  expect(selectedPostsChip(mine), findsOneWidget);
                  expect(h.cubit.state.filter, PostsFilter.authored);
                  for (final excerpt in authored) {
                    expect(postRowWith(excerpt), findsOneWidget);
                  }
                  expect(postRowWith(received), findsNothing);
                  expect(
                    find.byType(PostFeedCard),
                    findsNWidgets(authored.length),
                  );
                }

                expectAuthoredRows();
                if (desktop) {
                  expect(find.byType(TenturaTopBar), findsNothing);
                  await tester.tap(find.byType(FloatingActionButton));
                  await settlePostsTab(tester);
                  final title = await _openAndCloseFreshComposer(
                    tester,
                    h,
                    find.text(lookupL10n(locale).postCreateMenuPost),
                    size,
                    fromRail: true,
                  );
                  expect(title, action);
                  expectAuthoredRows();
                  return;
                }
                expect(find.byType(NavigationRail), findsNothing);
                final button = tester.widget<IconButton>(_postsToolbarAction);
                final glyphs = tester
                    .widgetList<Icon>(
                      find.descendant(
                        of: _postsToolbarAction,
                        matching: find.byType(Icon),
                      ),
                    )
                    .map((icon) => icon.icon)
                    .toList();
                final hasAdd = find
                    .descendant(
                      of: find.byType(TenturaTopBar),
                      matching: find.byIcon(Icons.add),
                    )
                    .evaluate()
                    .isNotEmpty;
                final title = await _openAndCloseFreshComposer(
                  tester,
                  h,
                  _postsToolbarAction,
                  size,
                );
                expectAuthoredRows();
                expect(
                  {
                    'toolbar tooltip': button.tooltip,
                    'toolbar glyphs': glyphs,
                    'toolbar contains add': hasAdd,
                    'composer header': title,
                  },
                  {
                    'toolbar tooltip': action,
                    'toolbar glyphs': [Icons.edit_square],
                    'toolbar contains add': false,
                    'composer header': action,
                  },
                );
              },
            );
          },
        );

        testWidgets('Active and Mine empty states open the same fresh composer '
            'at ${viewport.name} ($language)', (tester) async {
          await tester.runAsync(loadBundledBodyFont);
          await withPostsTab(
            tester,
            size: size,
            locale: locale,
            textScale: scale,
            withHomeRail: true,
            wire: PostsTabWire([]),
            body: (h) async {
              final labels = <String, List<String?>>{};
              for (final filter in [active, mine]) {
                if (filter == mine) {
                  await pickPostsFilter(tester, current: active, next: mine);
                }
                final button = find.descendant(
                  of: postsEmptyState,
                  matching: find.byType(FilledButton),
                );
                final text = find.descendant(
                  of: button,
                  matching: find.byType(Text),
                );
                _expectOnScreen(tester, text, size);
                expect(
                  tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
                  isFalse,
                );
                final copy = tester
                    .widgetList<Text>(text)
                    .map((t) => t.data)
                    .toList();
                final title = await _openAndCloseFreshComposer(
                  tester,
                  h,
                  button,
                  size,
                );
                expect(selectedPostsChip(filter), findsOneWidget);
                expect(postsEmptyState, findsOneWidget);
                labels[filter] = [...copy, title];
              }
              expect(labels, {
                for (final filter in [active, mine]) filter: [action, action],
              });
            },
          );
        });
      }
    }
  });

  group('Single-column Posts layout', () {
    const phone = Size(390, 844);
    const desktop = Size(1440, 900);
    for (final (size, brightness, locale, scale) in [
      for (final theme in [Brightness.light, Brightness.dark])
        for (final viewport in [phone, desktop])
          (viewport, theme, const Locale('en'), 1.0),
      (const Size(1024, 768), Brightness.light, const Locale('en'), 1.0),
      (const Size(375, 667), Brightness.light, const Locale('ru'), 1.3),
    ]) {
      testWidgets(
        'the feed fits and centres beside any rail at $size, '
        '${brightness.name}, $locale, ${scale}x text',
        (tester) async {
          await tester.runAsync(loadBundledBodyFont);
          final now = DateTime.now().toUtc();
          final excerpt = locale.languageCode == 'ru'
              ? 'Кто сможет помочь с переездом в субботу утром?'
              : 'Can anyone help with the move on Saturday morning?';
          await withPostsTab(
            tester,
            size: size,
            brightness: brightness,
            locale: locale,
            textScale: scale,
            withHomeRail: true,
            wire: PostsTabWire([
              myPostsWireRow(
                id: 'Bfeed00000001',
                excerpt: excerpt,
                isAuthor: true,
                lastActivityAt: now,
                expiresAt: now.add(const Duration(hours: 18)),
              ),
            ]),
            body: (h) async {
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
              if (locale.languageCode == 'ru') {
                await pickPostsFilter(tester, current: 'Активные', next: 'Мои');
                await tester.pumpAndSettle();
                expect(h.cubit.state.filter, PostsFilter.authored);
                expect(tester.takeException(), isNull);
              }
              final card = find.byType(PostFeedCard);
              expect(card, findsOneWidget);
              expect(find.text(excerpt), findsOneWidget);
              final context = tester.element(card);
              expect(Theme.of(context).brightness, brightness);
              expect(Localizations.localeOf(context), locale);
              expect(MediaQuery.textScalerOf(context).scale(10), 10 * scale);
              final feed = tester.getRect(find.byType(PostsTabView));
              expect(feed.width, inInclusiveRange(1, 600));
              expect(tester.getRect(card).overlaps(feed), isTrue);
              expect(
                find.byKey(TenturaListDetailLayout.listPaneKey),
                findsNothing,
              );
              expect(find.text('Choose a post to open it here'), findsNothing);
              final rail = find.byType(NavigationRail);
              if (size.width >= 1024) {
                expect(rail, findsOneWidget);
                final startGap = feed.left - tester.getRect(rail).right;
                final endGap = size.width - feed.right;
                expect(startGap, isNonNegative);
                expect(endGap, isNonNegative);
                // Its filters stand in the start gutter; at 1024 px it is too
                // narrow for them and the feed moves aside.
                expect(find.byKey(PostsFilterPane.paneKey), findsOneWidget);
                if (size.width == 1440) {
                  expect(startGap, closeTo(endGap, 1));
                } else {
                  expect(startGap, greaterThan(endGap));
                }
              } else {
                expect(rail, findsNothing);
              }
              expect(find.byType(TenturaListDetailSelection), findsNothing);
              if (size.width == 1024) {
                await tester.tap(card);
                await tester.pumpAndSettle();
                expect(h.router.pushed, [isA<PostViewRoute>()]);
                final route = h.router.pushed.single as PostViewRoute;
                expect(route.args!.id, 'Bfeed00000001');
                expect(route.args!.messageId, isNull);
              }
              expect(tester.takeException(), isNull);
            },
          );
        },
      );
    }
  });

  for (final (locale, title, scale) in [
    (const Locale('en'), 'Posts', 1.0),
    (const Locale('ru'), 'Посты', 1.3),
  ]) {
    testWidgets(
      'the Posts page heading scrolls away with the feed in ${locale.languageCode}',
      (tester) async {
        final now = DateTime.now().toUtc();
        const size = Size(375, 667);
        await tester.runAsync(loadBundledBodyFont);
        await withPostsTab(
          tester,
          size: size,
          locale: locale,
          textScale: scale,
          wire: PostsTabWire([
            for (var i = 0; i < 10; i++)
              myPostsWireRow(
                id: 'Bpost000000$i',
                excerpt: 'Live post $i',
                lastActivityAt: now.subtract(Duration(minutes: i)),
                expiresAt: now.add(const Duration(days: 1)),
                isAuthor: i == 0,
              ),
            myPostsWireRow(
              id: 'Bdraft000001',
              excerpt: 'Сохранённый черновик',
              lastActivityAt: now,
              isAuthor: true,
              status: 3,
            ),
            myPostsWireRow(
              id: 'Barchive0001',
              excerpt: 'Архивный пост',
              lastActivityAt: now.subtract(const Duration(days: 2)),
              expiresAt: now.subtract(const Duration(days: 1)),
            ),
          ]),
          body: (h) async {
            final feed = find.byType(PostsTabView);
            final heading = titleIn(feed, title);
            expect(heading.hitTestable(), findsOneWidget);
            expect(
              tester.widget<Text>(heading).style,
              TenturaText.pageTitle(tester.element(heading)),
            );
            if (locale.languageCode == 'ru') {
              expectRussianPhoneTypography(
                tester,
                find.byType(ConversationsScreen),
              );
              expect(tester.takeException(), isNull, reason: 'Active fits');
              var current = 'Активные';
              for (final (label, filter) in [
                ('Мои', PostsFilter.authored),
                ('Черновики', PostsFilter.drafts),
                ('Архив', PostsFilter.archived),
                ('Активные', PostsFilter.active),
              ]) {
                await pickPostsFilter(tester, current: current, next: label);
                expect(h.cubit.state.filter, filter);
                expect(heading.hitTestable(), findsOneWidget);
                expect(tester.takeException(), isNull, reason: '«$label» fits');
                current = label;
              }
            }
            final view = find.ancestor(
              of: heading,
              matching: find.byType(CustomScrollView),
            );
            expect(
              view,
              findsOneWidget,
              reason: 'The heading belongs to the feed slivers',
            );
            final scroll = verticalRootScroll(feed);
            expect(scroll, findsOneWidget);
            final position = tester.state<ScrollableState>(scroll).position;
            expect(position.pixels, 0);
            await tester.drag(scroll, const Offset(0, -400));
            await settlePostsTab(tester);
            expect(position.pixels, greaterThan(0));
            expect(heading.hitTestable(), findsNothing);
          },
        );
      },
    );
  }

  testWidgets(
    'Activity moves its title from the list to the toolbar in Russian',
    (
      tester,
    ) async {
      const size = Size(375, 667);
      await tester.runAsync(loadBundledBodyFont);
      useTitleTestViewport(tester, size, 1.3);
      await _pumpInbox(
        tester,
        logicalSize: size,
        conversations: false,
        activity: [
          for (var i = 0; i < 24; i++)
            AttentionReceipt(
              id: 'help-$i',
              category: 'requestProgress',
              kind: 'helpOfferSubmitted',
              priority: 'normal',
              title: 'Предложена помощь',
              body: 'Уборка парка $i',
              actionUrl: '/#/view?id=beacon-$i',
              createdAt: DateTime.utc(2026, 6, 19, 16, i),
              collapsedCount: 1,
              presentationKey: 'help_offer_submitted',
              presentationPayloadJson: '{}',
              surface: AttentionSurface.activity,
              beaconId: 'beacon-$i',
              itemKind: AttentionItemKind.requestActivity,
            ),
        ],
      );
      final screen = find.byType(InboxScreen);
      final l10n = L10n.of(tester.element(screen))!;
      await expectRootTitleHandoff(
        tester,
        screen: screen,
        scroll: verticalRootScroll(screen),
        title: l10n.inbox,
        returnToTop: false,
      );
    },
  );

  testWidgets('Activity shows «Для вас» alone, with no tabs', (tester) async {
    await _pumpInbox(tester, posts: [_unreadPost('Pa')], conversations: false);

    expect(find.byType(TabBar), findsNothing);
    expect(find.byType(ActivityStreamView), findsOneWidget);
    expect(find.byType(PostsTabView), findsNothing);
  });

  testWidgets("Conversations lists the viewer's Posts", (tester) async {
    await _pumpInbox(tester, posts: [_unreadPost('Pa'), _unreadPost('Pb')]);

    expect(find.byType(PostsTabView), findsOneWidget);
    expect(postFeedEntries(), findsNWidgets(2));
  });

  for (final language in ['en', 'ru']) {
    testWidgets(
      'Posts shows the complete paused date and can resume in $language',
      (tester) async {
        final viewer = registerPausedToolbarProfile();
        await _pumpInbox(
          tester,
          posts: [_unreadPost('Pa')],
          logicalSize: const Size(375, 667),
          locale: Locale(language),
        );
        final bar = find.byType(AppBar);
        final l10n = lookupL10n(Locale(language));
        await expectCompactPausedToolbar(
          tester,
          bar: bar,
          title: find.descendant(
            of: find.byType(TenturaPageTitle),
            matching: find.text(l10n.activityTabConversations),
          ),
          viewer: viewer,
        );
      },
    );
  }

  for (final size in const [Size(390, 800), Size(375, 667)]) {
    testWidgets('Posts keeps the chat action but no account action at $size', (
      tester,
    ) async {
      await _pumpInbox(tester, posts: [_unreadPost('Pa')], logicalSize: size);
      final bar = find.byType(AppBar);
      expect(
        find
            .descendant(
              of: bar,
              matching: find.byTooltip(
                lookupL10n(const Locale('ru')).postsTabNewPost,
              ),
            )
            .hitTestable(),
        findsOneWidget,
      );
      expectNoToolbarAccount(bar, lookupL10n(const Locale('ru')));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('regular and wider: no avatar in the bar (the rail has it)', (
    tester,
  ) async {
    await _pumpInbox(tester, posts: [_unreadPost('Pa')]);
    final bar = find.byType(AppBar);
    expect(bar, findsOneWidget);
    expect(
      find.descendant(of: bar, matching: find.byType(TenturaAvatar)),
      findsNothing,
    );
  });

  testWidgets('a narrow window shows the list alone', (tester) async {
    await _pumpInbox(tester, posts: [_unreadPost('Pa')]);

    expect(find.byKey(TenturaListDetailLayout.listPaneKey), findsNothing);
  });

  testWidgets('reselecting Conversations scrolls the list to the top', (
    tester,
  ) async {
    await _pumpInbox(
      tester,
      posts: [for (var i = 0; i < 30; i++) _unreadPost('P$i')],
    );
    final list = find.byType(Scrollable).first;
    await tester.drag(list, const Offset(0, -600));
    await _settle(tester);
    final position = tester.state<ScrollableState>(list).position;
    expect(position.pixels, greaterThan(0));

    _reselect.bump(HomeTab.conversations);
    await _settle(tester);

    expect(position.pixels, 0);
  });

  group('Conversations nav dot', () {
    Finder dot() => find.descendant(
      of: find.byType(ConversationsNavbarItem),
      matching: find.byType(Badge),
    );

    testWidgets('shows while a Post has unread messages', (tester) async {
      await _pumpInbox(tester, posts: [_unreadPost('Pa', unreadCount: 0)]);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(body: ConversationsNavbarItem()),
        ),
      );
      expect(dot(), findsNothing);

      _postsRepository.posts = [_unreadPost('Pa')];
      await GetIt.I<PostsCase>().myPosts();
      await tester.pump();
      expect(dot(), findsOneWidget);

      _postsRepository.posts = [_unreadPost('Pa', unreadCount: 0)];
      await GetIt.I<PostsCase>().myPosts();
      await tester.pump();
      await tester.pump();
      expect(dot(), findsNothing);
    });
  });

  group('Single-column Posts on a wide window', () {
    const wide = Size(1440, 900);

    testWidgets('the feed replaces the empty chat pane in Russian', (
      tester,
    ) async {
      await _pumpInbox(tester, posts: [_unreadPost('Pa')], logicalSize: wide);
      expect(postFeedEntry('Pa').hitTestable(), findsOneWidget);
      expect(find.text('Выберите пост, чтобы открыть его здесь'), findsNothing);
      expect(find.byKey(TenturaListDetailLayout.listPaneKey), findsNothing);
      expect(
        tester.getSize(find.byType(PostsTabView)).width,
        lessThanOrEqualTo(600),
      );
    });

    testWidgets('the filters stand left of the feed, not above it', (
      tester,
    ) async {
      await _pumpInbox(tester, posts: [_unreadPost('Pa')], logicalSize: wide);
      final pane = find.byKey(PostsFilterPane.paneKey);
      final feed = find.byType(PostsTabView);
      expect(find.byType(TenturaFilterChipRow<PostsFilter>), findsNothing);
      expect(titleIn(feed, 'Посты'), findsNothing);
      expect(titleIn(pane, 'Посты'), findsOneWidget);
      expect(
        tester.getTopRight(pane).dx,
        lessThan(tester.getTopLeft(feed).dx),
      );
      final row = find.descendant(of: pane, matching: find.text('Черновики'));
      final before = tester.getRect(row);
      await tester.tap(row);
      await _settle(tester);
      expect(postFeedEntry('Pa'), findsNothing);
      expect(tester.getRect(row), before);
      expect(tester.takeException(), isNull);
    });

    for (final size in [wide, const Size(1024, 768)]) {
      testWidgets('each filter has its own summary at ${size.width}', (
        tester,
      ) async {
        await _pumpInbox(
          tester,
          posts: [_unreadPost('Pa'), _unreadPost('Pb')],
          logicalSize: size,
        );
        final pane = find.byKey(PostsFilterPane.paneKey);
        Finder row(String label) =>
            find.descendant(of: pane, matching: find.text(label));
        final l10n = lookupL10n(const Locale('ru'));
        final filters = [
          (l10n.postsFilterActive, l10n.postsSummaryActive(2)),
          (l10n.postsFilterAuthored, l10n.postsSummaryMine(0)),
          (l10n.postsFilterDrafts, l10n.postsSummaryDrafts(0)),
          (l10n.postsTabArchive, l10n.postsSummaryArchived),
        ];
        List<Rect> rows() => [
          for (final (label, _) in filters) tester.getRect(row(label)),
        ];
        final before = rows();
        for (final (label, summary) in filters) {
          await tester.tap(row(label));
          await _settle(tester);
          expect(row(summary), findsOneWidget, reason: label);
          expect(rows(), before, reason: label);
        }
      });
    }

    testWidgets('Activity lists its archives as filters, with no menu', (
      tester,
    ) async {
      await _pumpInbox(tester, conversations: false, logicalSize: wide);
      final pane = find.byKey(ActivityFilterPane.paneKey);
      Finder row(String label) =>
          find.descendant(of: pane, matching: find.text(label));
      expect(find.byIcon(Icons.more_vert), findsNothing);
      expect(titleIn(pane, 'Активность'), findsOneWidget);
      expect(
        titleIn(find.byType(ActivityStreamView), 'Активность'),
        findsNothing,
      );
      for (final label in [
        'Актуальное',
        'Слежу',
        'Убранные',
        'История',
      ]) {
        expect(row(label).hitTestable(), findsOneWidget, reason: label);
      }
      expect(
        tester.getSize(find.byType(ActivityStreamView)).width,
        TenturaSpacing.requestsColumnMaxWidth,
      );
      await tester.tap(row('Актуальное'));
      expect(_router.pushed, isEmpty);
      await tester.tap(row('Слежу'));
      expect(_router.pushed.single, isA<InboxWatchingRoute>());
    });

    testWidgets('the tapped Post is pushed without selecting either card', (
      tester,
    ) async {
      await _pumpInbox(
        tester,
        posts: [_unreadPost('Pa'), _unreadPost('Pb')],
        logicalSize: wide,
      );
      await tester.tap(postFeedEntry('Pb'));
      expect(_router.pushed, [isA<PostViewRoute>()]);
      expect((_router.pushed.single as PostViewRoute).args!.id, 'Pb');
      await _settle(tester);
      expect(postFeedEntryIsSelected(postFeedEntry('Pb')), isFalse);
      expect(postFeedEntryIsSelected(postFeedEntry('Pa')), isFalse);
      expect(find.byType(TenturaListDetailSelection), findsNothing);
    });

    testWidgets(
      'returning to a refreshed feed leaves no stale Post or selection',
      (tester) async {
        await _pumpInbox(
          tester,
          posts: [_unreadPost('Pa'), _unreadPost('Pb')],
          logicalSize: wide,
        );
        // The recording router completes each push immediately, like Back.
        await tester.tap(postFeedEntry('Pa'));
        expect(_router.pushed, [isA<PostViewRoute>()]);
        await _settle(tester);
        expect(postFeedEntryIsSelected(postFeedEntry('Pa')), isFalse);
        await tester.tap(postFeedEntry('Pb'));
        expect(
          _router.pushed.whereType<PostViewRoute>().map((r) => r.args!.id),
          ['Pa', 'Pb'],
        );
        await _settle(tester);
        _postsRepository.posts = [_unreadPost('Pa')];
        _emitPostsChange();
        await _settle(tester);
        expect(postFeedEntry('Pb'), findsNothing);
        expect(postFeedEntryIsSelected(postFeedEntry('Pa')), isFalse);
        expect(find.byType(TenturaListDetailSelection), findsNothing);
      },
    );
  });
}
