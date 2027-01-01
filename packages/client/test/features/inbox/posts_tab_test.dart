// The «Разговоры» tab of Activity lists every Post the viewer is in. These
// tests pin the three things the tab owns on the client: the order of the
// list (pinned first, then by last activity), the lifetime split into «Сейчас» /
// «Архив» against an injected clock, and the refetch after the server says
// a Post changed. The server's `myPosts` query only filters and counts; the
// ordering and the split are decided here.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/domain/port/posts_repository_port.dart';
import 'package:tentura/features/inbox/ui/bloc/posts_cubit.dart';
import 'package:tentura/features/inbox/ui/widget/posts_tab_view.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/phone_surface.dart';
import '../../support/post_feed_finders.dart';
import '../../support/posts_case_test_support.dart';
import '../../support/statement_app_harness.dart';
import '../../support/test_realtime_sync.dart';
import 'activity_forward_removal_support.dart';
import 'activity_quiet_group_support.dart';
import 'post_feed_card_test_support.dart';
import 'posts_russian_copy.dart';
import 'posts_tab_wire_test_support.dart';
import '../../support/unread_marker_expectations.dart';
import '../../support/count_badge_expectations.dart';

final _now = DateTime.utc(2026, 10, 3, 12);

PostSummary _post(
  String id, {
  String authorName = 'Анна',
  String? rootExcerpt,
  String? lastMessageExcerpt,
  DateTime? lastActivityAt,
  DateTime? pinnedAt,
  DateTime? mutedUntil,
  DateTime? expiresAt,
  int unreadCount = 0,
  bool isAuthor = false,
  BeaconStatus status = BeaconStatus.open,
}) => PostSummary(
  id: id,
  authorId: 'U$id',
  authorName: authorName,
  rootExcerpt: rootExcerpt ?? 'Корень $id',
  lastMessageExcerpt: lastMessageExcerpt,
  lastActivityAt: lastActivityAt ?? _now,
  pinnedAt: pinnedAt,
  mutedUntil: mutedUntil,
  expiresAt: expiresAt,
  unreadCount: unreadCount,
  isAuthor: isAuthor,
  status: status,
);

DateTime _ago(Duration d) => _now.subtract(d);

final class _FakePostsRepository implements PostsRepositoryPort {
  List<PostSummary> posts = const [];
  int myPostsCalls = 0;
  bool fail = false;

  @override
  Future<List<PostSummary>> myPosts() async {
    myPostsCalls++;
    if (fail) throw StateError('myPosts offline');
    return posts;
  }

  @override
  Future<PostSummary?> postSummary(String id) async =>
      posts.where((p) => p.id == id).firstOrNull;
}

Future<void> _settle() async {
  for (var i = 0; i < 12; i++) {
    await Future<void>.microtask(() {});
  }
  await Future<void>.delayed(const Duration(milliseconds: 20));
}

RealtimeEntityChange _beaconChange(
  String id, {
  RealtimeOperation operation = RealtimeOperation.update,
}) => RealtimeEntityChange(
  kind: RealtimeEntityKind.beacon,
  aggregateId: id,
  operation: operation,
  source: RealtimeChangeSource.serverInvalidation,
);

List<String> _ids(List<PostSummary> posts) => [for (final p in posts) p.id];

PostsCubit? cubitOrNull;

PostsCubit get cubit => cubitOrNull!;

Future<void> _pumpPostsTab(
  WidgetTester tester,
  Future<PostsCubit> Function() buildCubit, {
  PostsTabView view = const PostsTabView(),
  PostsFilter filter = PostsFilter.active,
  ThemeData? theme,
}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final cubit = (await tester.runAsync(buildCubit))!..setFilter(filter);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ru'),
      theme: theme ?? TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: MediaQuery(
        data: const MediaQueryData(size: Size(800, 1600)),
        child: TenturaResponsiveScope(
          child: Scaffold(
            body: BlocProvider<PostsCubit>.value(
              value: cubit,
              child: view,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void registerPostsFeedContrast() {
  for (final theme in unreadMarkerThemes) {
    testWidgets(
      'Unread marker: the Posts feed distinguishes two new replies from a read card in ${theme.brightness.name}',
      (tester) async {
        final sync = buildTestRealtimeSync();
        addTearDown(sync.port.dispose);
        final repository = _FakePostsRepository()
          ..posts = [_post('Punread', unreadCount: 2), _post('Pread')];
        await _pumpPostsTab(tester, () async {
          final cubit = PostsCubit(
            postsCase: buildTestPostsCase(repository, sync.case_),
            clock: () => _now,
          );
          addTearDown(cubit.close);
          await _settle();
          return cubit;
        }, theme: theme);
        final unread = postFeedEntry('Punread');
        final context = tester.element(unread);
        final label = L10n.of(context)!.postCardNewReplies(2);
        final badge = find.descendant(
          of: unread,
          matching: countBadgeWithLabel(label),
        );
        expect(postFeedEntry('Pread'), findsOneWidget);
        expect(
          find.descendant(
            of: postFeedEntry('Pread'),
            matching: find.byType(TenturaCountBadge),
          ),
          findsNothing,
        );
        expectUnreadMarker(
          tester,
          badge,
          label: label,
          surfaces: [context.tt.card],
        );
      },
    );
  }
}

void main() {
  group('Post feed card on the Posts screen', () {
    testWidgets(
      'serves the author, three-line body, time left and totals, then opens that post',
      (tester) async {
        final now = DateTime.now().toUtc();
        const id = 'Bpostwire0001';
        const excerpt = 'Meet at the trailhead, bring water';
        final wire = PostsTabWire([
          myPostsWireRow(
              id: id,
              excerpt: excerpt,
              lastActivityAt: now,
              expiresAt: now.add(const Duration(hours: 18)),
            )
            ..['authorName'] = 'Sasha from the wire'
            ..['forwardedByName'] = 'Joris'
            ..['participantCount'] = 1
            ..['replyCount'] = 3,
        ]);

        await withPostsTab(
          tester,
          size: kPhoneSurface,
          wire: wire,
          locale: const Locale('en'),
          body: (h) async {
            final body = find.text(excerpt);
            expect(body, findsOneWidget);
            final entry = postFeedEntry(id);
            expect(entry, findsOneWidget);
            // Identify the replacement on the real list without a pre-change
            // import that could only fail to compile.
            expect(tester.widget(entry).runtimeType.toString(), 'PostFeedCard');
            final card = find.ancestor(
              of: body,
              matching: find.byType(TenturaTechCard),
            );
            expect(card, findsOneWidget);
            Finder inCard(Finder finder) =>
                find.descendant(of: card, matching: finder);
            expect(inCard(find.text('Sasha from the wire')), findsOneWidget);
            expect(tester.widget<Text>(body).maxLines, 2);
            final pill = inCard(find.byType(TenturaLifetimePill));
            expect(pill, findsOneWidget);
            expect(
              find.descendant(of: pill, matching: find.text('18 h left')),
              findsOneWidget,
            );
            expect(
              inCard(find.text('2 people · 3 replies', findRichText: true)),
              findsOneWidget,
            );

            final summary = find.semantics.byPredicate((node) {
              if (node.isMergedIntoParent) return false;
              return [
                'Sasha from the wire',
                'via Joris',
                '18 hours left',
                excerpt,
                '2 people · 3 replies',
              ].every(node.label.contains);
            }).evaluate();
            expect(summary, hasLength(1));
            expect(summary.single.label, isNot(contains('Open')));
            final action = inCard(
              find.widgetWithText(TextButton, 'Open'),
            ).hitTestable();
            expect(action, findsOneWidget);
            final open = tester.getSemantics(action);
            expect(open.id, isNot(summary.single.id));
            expect(open.label, 'Open');
            expect(open.flagsCollection.isButton, isTrue);

            expect(h.router.pushed, isEmpty);
            await tester.tap(action);
            await settlePostsTab(tester);
            expect(h.router.pushed, hasLength(1));
            expect(h.router.pushed.single, isA<PostViewRoute>());
            expect(h.openedChats, [id]);
          },
        );
      },
    );

    testWidgets(
      'keeps Russian post content and countdown on screen at 375×667 and 1.3× text',
      (tester) async {
        final now = DateTime.now().toUtc();
        const excerpt = 'Сбор у вокзала в субботу';
        await withPostsTab(
          tester,
          size: kPhoneSurface,
          textScale: 1.3,
          wire: PostsTabWire([
            myPostsWireRow(
                id: 'Bpostwire0002',
                excerpt: excerpt,
                lastActivityAt: now,
                expiresAt: now.add(const Duration(days: 2)),
                isAuthor: true,
              )
              ..['authorName'] = 'Александра Константинопольская'
              ..['participantCount'] = 1
              ..['replyCount'] = 3
              ..['unreadCount'] = 1
              ..['mutedForever'] = true,
          ]),
          body: (_) async {
            expect(tester.takeException(), isNull);
            expectVisibleOnSurface(tester, find.text(excerpt));
            final pill = find.byType(TenturaLifetimePill);
            expectVisibleOnSurface(tester, pill);
            expectVisibleOnSurface(
              tester,
              find.descendant(of: pill, matching: find.text('осталось 2 д')),
            );
            expectVisibleOnSurface(
              tester,
              find.widgetWithText(TextButton, 'Открыть'),
            );
          },
        );
      },
    );
  });

  test('unread marker includes pinned, active and quiet conversations', () {
    final unread = _post('unread', unreadCount: 1);
    final read = _post('read');
    expect(const PostsState().hasUnread, isFalse);
    expect(
      PostsState(pinned: [read], active: [read], archive: [read]).hasUnread,
      isFalse,
    );
    expect(PostsState(pinned: [unread]).hasUnread, isTrue);
    expect(PostsState(active: [unread]).hasUnread, isTrue);
    expect(PostsState(archive: [unread]).hasUnread, isTrue);
  });
  late _FakePostsRepository repository;
  late ({RealtimeSyncCase case_, TestRealtimeSyncPort port}) sync;

  Future<PostsCubit> buildCubit() async {
    final postsCase = buildTestPostsCase(
      repository,
      sync.case_,
    );
    cubitOrNull = PostsCubit(postsCase: postsCase, clock: () => _now);
    await _settle();
    return cubit;
  }

  setUp(() {
    repository = _FakePostsRepository();
    sync = buildTestRealtimeSync();
  });

  tearDown(() async {
    await cubitOrNull?.close();
    cubitOrNull = null;
    await sync.port.dispose();
  });

  group('conversation ordering', () {
    test('pinned Posts come first, the most recently pinned on top', () async {
      repository.posts = [
        _post('Pquiet', lastActivityAt: _ago(const Duration(hours: 1))),
        _post(
          'Ppin_old',
          lastActivityAt: _ago(const Duration(hours: 5)),
          pinnedAt: _ago(const Duration(days: 3)),
        ),
        _post(
          'Ppin_new',
          lastActivityAt: _ago(const Duration(hours: 9)),
          pinnedAt: _ago(const Duration(hours: 2)),
        ),
      ];
      await buildCubit();

      expect(_ids(cubit.state.pinned), ['Ppin_new', 'Ppin_old']);
      expect(_ids(cubit.state.active), ['Pquiet']);
    });

    test('unpinned Posts are ordered by last activity, newest first', () async {
      repository.posts = [
        _post('Pb', lastActivityAt: _ago(const Duration(hours: 5))),
        _post('Pc', lastActivityAt: _ago(const Duration(minutes: 3))),
        _post('Pa', lastActivityAt: _ago(const Duration(hours: 1))),
      ];
      await buildCubit();

      expect(_ids(cubit.state.active), ['Pc', 'Pa', 'Pb']);
      expect(cubit.state.pinned, isEmpty);
    });

    test(
      'a pinned Post never leaves the pinned section for being quiet',
      () async {
        repository.posts = [
          _post(
            'Pold_pin',
            lastActivityAt: _ago(const Duration(days: 30)),
            pinnedAt: _ago(const Duration(days: 29)),
          ),
        ];
        await buildCubit();

        expect(_ids(cubit.state.pinned), ['Pold_pin']);
        expect(cubit.state.active, isEmpty);
        expect(cubit.state.archive, isEmpty);
      },
    );
  });

  group('Filter-specific Posts empty states', () {
    for (final (filter, title, body, offersNewPost) in [
      (
        'Active',
        'No active posts',
        'Share something with your trusted people. Posts last up to 3 days.',
        true,
      ),
      ('Mine', 'You have no posts yet', null, true),
      (
        'Drafts',
        'No drafts',
        'Posts you save without publishing appear here.',
        false,
      ),
      (
        'Archived',
        'No archived posts',
        'Posts appear here when their time ends.',
        false,
      ),
    ]) {
      testWidgets(
        '$filter explains its own empty feed and offers the appropriate action',
        (
          tester,
        ) async {
          await withPostsTab(
            tester,
            size: kPhoneSurface,
            locale: const Locale('en'),
            wire: PostsTabWire([]),
            body: (_) async {
              if (filter != 'Active') {
                await pickPostsFilter(tester, current: 'Active', next: filter);
              }
              expect(postsEmptyState, findsOneWidget);
              Finder inEmpty(Finder target) =>
                  find.descendant(of: postsEmptyState, matching: target);
              expect(inEmpty(find.text(title)), findsOneWidget);
              if (body != null) {
                expect(inEmpty(find.text(body)), findsOneWidget);
              }
              if (offersNewPost) {
                expect(
                  inEmpty(
                    find.widgetWithText(FilledButton, 'New post'),
                  ).hitTestable(),
                  findsOneWidget,
                );
              }
              if (!offersNewPost) {
                expect(inEmpty(find.text('New post')), findsNothing);
                expect(
                  inEmpty(
                    find.text(lookupL10n(const Locale('en')).postsTabNewPost),
                  ),
                  findsNothing,
                );
              }
              if (filter == 'Archived') {
                expect(
                  inEmpty(
                    find.byWidgetPredicate(
                      (widget) =>
                          widget is ButtonStyleButton || widget is IconButton,
                    ),
                  ),
                  findsNothing,
                );
              }
            },
          );
        },
      );
    }

    testWidgets(
      'the Active empty state keeps its title and switches to Drafts through the shortcut',
      (
        tester,
      ) async {
        const excerpt = 'Saved for later';
        await withPostsTab(
          tester,
          size: kPhoneSurface,
          locale: const Locale('en'),
          wire: PostsTabWire([
            myPostsWireRow(
              id: 'Bdraft000001',
              excerpt: excerpt,
              lastActivityAt: _now,
              isAuthor: true,
              status: 3,
            ),
          ]),
          body: (_) async {
            final shortcut = find.descendant(
              of: postsEmptyState,
              matching: find.text('Drafts (1)'),
            );
            expect(shortcut.hitTestable(), findsOneWidget);
            expect(
              find.descendant(
                of: postsEmptyState,
                matching: find.text('New post'),
              ),
              findsOneWidget,
            );
            final title = tester
                .widget<Text>(find.byKey(TenturaEmptyState.titleKey))
                .data;
            await tester.tap(shortcut);
            await settlePostsTab(tester);
            expect(selectedPostsChip('Drafts'), findsOneWidget);
            expect(postRowWith(excerpt), findsOneWidget);
            expect(title, 'No active posts');
          },
        );
      },
    );
  });

  group('Russian copy on the Posts feed', () {
    const ru = Locale('ru');
    final l10n = lookupL10n(ru);

    testWidgets(
      'the Russian Active empty state offers New post and the Drafts shortcut',
      (tester) async {
        await withPostsTab(
          tester,
          size: kPhoneSurface,
          wire: PostsTabWire([
            myPostsWireRow(
              id: 'Bdraft000001',
              excerpt: 'Черновик',
              lastActivityAt: _now,
              isAuthor: true,
              status: 3,
            ),
          ]),
          body: (_) async {
            for (final label in [
              'Новый пост',
              l10n.myWorkEmptyDraftsShortcut(1),
            ]) {
              expect(
                find.descendant(
                  of: postsEmptyState,
                  matching: find.text(label),
                ),
                findsOneWidget,
              );
            }
            expect(tester.takeException(), isNull);
          },
        );
      },
    );
    final now = DateTime(2026, 12, 5, 12).toUtc();
    final expiry = DateTime(2026, 12, 4, 12).toUtc();

    setUp(() => RelativeTimestampTicker.debugClock = () => now);
    tearDown(() => RelativeTimestampTicker.debugClock = null);

    testWidgets(
      'a saved draft spells out its editing age, untitled fallback and Continue',
      (tester) async {
        await withPostsTab(
          tester,
          size: kPhoneSurface,
          locale: ru,
          clock: () => now,
          wire: PostsTabWire([
            myPostsWireRow(
              id: 'Bdraft000001',
              excerpt: '',
              lastActivityAt: now.subtract(const Duration(hours: 2)),
              isAuthor: true,
              status: BeaconStatus.draft.smallintValue,
            ),
          ]),
          body: (_) async {
            await pickPostsFilter(
              tester,
              current: l10n.postsFilterActive,
              next: l10n.postsFilterDrafts,
            );
            final card = find.byType(TenturaTechCard);
            expect(card, findsOneWidget);
            for (final label in [
              ruDraftEyebrow,
              ruDraftEdited,
              ruDraftUntitled,
            ]) {
              expect(
                find.descendant(
                  of: card,
                  matching: find.text(label, findRichText: true),
                ),
                findsOneWidget,
              );
            }
            expect(
              find.descendant(
                of: card,
                matching: find.widgetWithText(FilledButton, ruDraftContinue),
              ),
              findsOneWidget,
            );
          },
        );
      },
    );

    testWidgets(
      'an expired post names its archive status, end date and read-only action',
      (tester) async {
        const excerpt = 'Поездка за город';
        await withPostsTab(
          tester,
          size: kPhoneSurface,
          locale: ru,
          clock: () => now,
          wire: PostsTabWire([
            myPostsWireRow(
              id: 'Bexpired0001',
              excerpt: excerpt,
              lastActivityAt: expiry.subtract(const Duration(days: 1)),
              expiresAt: expiry,
            ),
          ]),
          body: (_) async {
            await pickPostsFilter(
              tester,
              current: l10n.postsFilterActive,
              next: l10n.postsTabArchive,
            );
            final card = postRowWith(excerpt);
            expect(card, findsOneWidget);
            expect(
              find.descendant(of: card, matching: find.text(ruArchivedTag)),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: card,
                matching: find.textContaining(
                  ruEndedDecember4,
                  findRichText: true,
                ),
              ),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: card,
                matching: find.widgetWithText(TextButton, ruView),
              ),
              findsOneWidget,
            );
          },
        );
      },
    );

    for (final MapEntry(key: filter, value: (title, body))
        in ruPostsEmpty.entries) {
      final label = postsFilterLabel(l10n, filter);
      testWidgets(
        'the «$label» filter explains its own empty state in Russian',
        (tester) async {
          await withPostsTab(
            tester,
            size: kPhoneSurface,
            locale: ru,
            wire: PostsTabWire([]),
            body: (_) async {
              if (filter != PostsFilter.active) {
                await pickPostsFilter(
                  tester,
                  current: l10n.postsFilterActive,
                  next: label,
                );
              }
              expect(
                find.descendant(
                  of: postsEmptyState,
                  matching: find.text(title),
                ),
                findsOneWidget,
              );
              if (body != null) {
                expect(
                  find.descendant(
                    of: postsEmptyState,
                    matching: find.text(body),
                  ),
                  findsOneWidget,
                );
              }
            },
          );
        },
      );
    }
  });

  group('closed Posts', () {
    group('Read-only action for closed posts', () {
      testWidgets(
        'a closed post offers View without an expiry date even with time left',
        (
          tester,
        ) async {
          final post = _post(
            'Pclosed',
            status: BeaconStatus.closed,
            expiresAt: _now.add(const Duration(hours: 2)),
          );
          var opens = 0;
          await tester.pumpWidget(
            postCardHost(post, now: _now, onOpen: () => opens++),
          );
          expect(find.text('closed'), findsOneWidget);
          expect(
            find.textContaining('ended ', findRichText: true),
            findsNothing,
          );
          expect(find.widgetWithText(TextButton, 'Open'), findsNothing);
          final view = find.widgetWithText(TextButton, 'View');
          expect(view.hitTestable(), findsOneWidget);
          await tester.tap(view);
          await tester.pump();
          expect(opens, 1);
        },
      );
    });

    test(
      'a closed Post sits in «Архив», even fresh; a pinned one stays pinned',
      () async {
        repository.posts = [
          _post('Popen', lastActivityAt: _ago(const Duration(minutes: 5))),
          _post(
            'Pclosed_fresh',
            lastActivityAt: _ago(const Duration(minutes: 1)),
            status: BeaconStatus.closed,
          ),
          _post(
            'Pclosed_pinned',
            lastActivityAt: _ago(const Duration(hours: 1)),
            pinnedAt: _ago(const Duration(minutes: 30)),
            status: BeaconStatus.closed,
          ),
        ];
        await buildCubit();

        expect(_ids(cubit.state.active), ['Popen']);
        expect(_ids(cubit.state.pinned), ['Pclosed_pinned']);
        expect(_ids(cubit.state.archive), ['Pclosed_fresh']);
      },
    );
  });

  group('the lifetime split against the injected clock', () {
    test('«Сейчас» and «Архив» are split at the deadline', () async {
      repository.posts = [
        _post(
          'Pjust_in',
          expiresAt: _now.add(const Duration(minutes: 1)),
        ),
        _post(
          'Pjust_out',
          expiresAt: _now.subtract(const Duration(minutes: 1)),
        ),
        _post('Pfresh', expiresAt: _now.add(const Duration(hours: 5))),
        _post('Pweek', expiresAt: _now.subtract(const Duration(days: 7))),
      ];
      await buildCubit();

      expect(_ids(cubit.state.active), ['Pjust_in', 'Pfresh']);
      expect(_ids(cubit.state.archive), ['Pjust_out', 'Pweek']);
    });

    test('a Post whose deadline is exactly now is already archived', () async {
      repository.posts = [
        _post('Pedge', expiresAt: _now),
        _post(
          'Pnearly',
          expiresAt: _now.add(const Duration(seconds: 1)),
        ),
      ];
      await buildCubit();

      expect(_ids(cubit.state.active), ['Pnearly']);
      expect(_ids(cubit.state.archive), ['Pedge']);
    });

    test('the split follows the clock, not the wall time', () async {
      repository.posts = [
        _post('P1', expiresAt: _now.add(const Duration(hours: 10))),
      ];
      final postsCase = buildTestPostsCase(
        repository,
        sync.case_,
      );
      cubitOrNull = PostsCubit(
        postsCase: postsCase,
        clock: () => _now.add(const Duration(days: 4)),
      );
      await _settle();

      expect(cubit.state.active, isEmpty);
      expect(_ids(cubit.state.archive), ['P1']);
    });
  });

  group('refetch on a server change', () {
    test(
      'a pin event refetches and the pinned Post jumps to the top',
      () async {
        repository.posts = [
          _post('Pa', lastActivityAt: _ago(const Duration(hours: 1))),
          _post('Pb', lastActivityAt: _ago(const Duration(hours: 2))),
        ];
        await buildCubit();
        expect(cubit.state.pinned, isEmpty);
        final callsBefore = repository.myPostsCalls;

        repository.posts = [
          _post('Pa', lastActivityAt: _ago(const Duration(hours: 1))),
          _post(
            'Pb',
            lastActivityAt: _ago(const Duration(hours: 2)),
            pinnedAt: _ago(const Duration(seconds: 5)),
          ),
        ];
        sync.port.emitChange(_beaconChange('Pb'));
        await _settle();

        expect(repository.myPostsCalls, callsBefore + 1);
        expect(_ids(cubit.state.pinned), ['Pb']);
        expect(_ids(cubit.state.active), ['Pa']);
      },
    );

    test(
      'a reply refetches and the Post moves up with its unread count',
      () async {
        repository.posts = [
          _post('Pa', lastActivityAt: _ago(const Duration(hours: 1))),
          _post('Pb', lastActivityAt: _ago(const Duration(hours: 2))),
        ];
        await buildCubit();
        final callsBefore = repository.myPostsCalls;

        repository.posts = [
          _post('Pa', lastActivityAt: _ago(const Duration(hours: 1))),
          _post(
            'Pb',
            lastActivityAt: _ago(const Duration(seconds: 3)),
            lastMessageExcerpt: 'Мария: я за, во сколько?',
            unreadCount: 2,
          ),
        ];
        sync.port.emitChange(_beaconChange('Pb'));
        await _settle();

        expect(repository.myPostsCalls, callsBefore + 1);
        expect(_ids(cubit.state.active), ['Pb', 'Pa']);
        expect(cubit.state.active.first.unreadCount, 2);
        expect(
          cubit.state.active.first.lastMessageExcerpt,
          'Мария: я за, во сколько?',
        );
      },
    );

    test('a mute refetches and the Post shows its mute expiry', () async {
      repository.posts = [_post('Pa')];
      await buildCubit();
      expect(cubit.state.active.single.mutedUntil, isNull);
      final callsBefore = repository.myPostsCalls;

      final until = _now.add(const Duration(hours: 3));
      repository.posts = [_post('Pa', mutedUntil: until)];
      sync.port.emitChange(_beaconChange('Pa'));
      await _settle();

      expect(repository.myPostsCalls, callsBefore + 1);
      expect(cubit.state.active.single.mutedUntil, until);
    });

    test(
      'leaving refetches and the Post disappears from every section',
      () async {
        repository.posts = [
          _post('Pa'),
          _post('Pquiet', lastActivityAt: _ago(const Duration(days: 5))),
          _post('Ppinned', pinnedAt: _ago(const Duration(hours: 1))),
        ];
        await buildCubit();
        final callsBefore = repository.myPostsCalls;

        repository.posts = [_post('Pa')];
        sync.port.emitChange(_beaconChange('Pquiet'));
        await _settle();
        sync.port.emitChange(_beaconChange('Ppinned'));
        await _settle();

        expect(repository.myPostsCalls, greaterThanOrEqualTo(callsBefore + 2));
        expect(_ids(cubit.state.active), ['Pa']);
        expect(cubit.state.archive, isEmpty);
        expect(cubit.state.pinned, isEmpty);
      },
    );

    test('every beacon operation refetches, including a delete', () async {
      repository.posts = [_post('Pa')];
      await buildCubit();

      for (final operation in RealtimeOperation.values) {
        final before = repository.myPostsCalls;
        sync.port.emitChange(_beaconChange('Pa', operation: operation));
        await _settle();
        expect(
          repository.myPostsCalls,
          before + 1,
          reason: 'beacon ${operation.name} must refetch',
        );
      }
    });

    test('a beacon change for a Post not in the list still refetches, so a '
        'newly addressed Post appears', () async {
      repository.posts = [_post('Pa')];
      await buildCubit();
      final callsBefore = repository.myPostsCalls;

      repository.posts = [
        _post('Pa'),
        _post('Pnew', unreadCount: 1),
      ];
      sync.port.emitChange(_beaconChange('Pnew'));
      await _settle();

      expect(repository.myPostsCalls, callsBefore + 1);
      expect(_ids(cubit.state.active).toSet(), {'Pa', 'Pnew'});
    });

    test('a change of another kind does not refetch', () async {
      repository.posts = [_post('Pa')];
      await buildCubit();
      final callsBefore = repository.myPostsCalls;

      sync.port.emitChange(
        RealtimeEntityChange(
          kind: RealtimeEntityKind.contact,
          aggregateId: 'Pa',
          operation: RealtimeOperation.update,
          source: RealtimeChangeSource.serverInvalidation,
        ),
      );
      await _settle();

      expect(repository.myPostsCalls, callsBefore);
    });

    test('a failed refetch keeps the list that was already shown', () async {
      repository.posts = [_post('Pa')];
      await buildCubit();

      repository.fail = true;
      sync.port.emitChange(_beaconChange('Pa'));
      await _settle();

      expect(_ids(cubit.state.active), ['Pa']);
    });
  });

  group('«Разговоры» list on screen', () {
    Future<void> pumpTab(
      WidgetTester tester, {
      PostsTabView view = const PostsTabView(),
      PostsFilter filter = PostsFilter.active,
    }) => _pumpPostsTab(tester, buildCubit, view: view, filter: filter);

    Finder rowOf(String id) => postFeedEntry(id);

    // A filter chip is not an inline section heading in the feed.
    Finder header(String text) => find.byElementPredicate((element) {
      final widget = element.widget;
      return widget is Text &&
          widget.data?.toLowerCase() == text.toLowerCase() &&
          element.findAncestorWidgetOfExactType<FilterChip>() == null;
    });

    for (final archived in [false, true]) {
      testWidgets(
        'Post feed card refreshes the ${archived ? 'archived' : 'active'} post after a reply deletion without rendering reply text',
        (tester) async {
          PostSummary post(String? excerpt) => _post(
            'Pa',
            rootExcerpt: 'Root message',
            lastMessageExcerpt: excerpt,
            expiresAt: archived
                ? _ago(const Duration(days: 1))
                : _now.add(const Duration(days: 1)),
          );
          repository.posts = [post('Deleted reply')];
          await pumpTab(
            tester,
            filter: archived ? PostsFilter.archived : PostsFilter.active,
          );
          expect(
            cubit.state.visiblePosts.single.lastMessageExcerpt,
            'Deleted reply',
          );
          expect(find.textContaining('Deleted reply'), findsNothing);
          final callsBefore = repository.myPostsCalls;

          // The server has removed the last reply; only its room-message
          // invalidation arrives, with no accompanying beacon change.
          repository.posts = [post('Previous reply')];
          void deleted(String messageId) => sync.port.emitChange(
            RealtimeEntityChange(
              kind: RealtimeEntityKind.roomMessage,
              aggregateId: 'Pa',
              childId: messageId,
              operation: RealtimeOperation.delete,
              source: RealtimeChangeSource.serverInvalidation,
            ),
          );
          await tester.runAsync(() async {
            deleted('last-reply');
            await _settle();
          });
          await tester.pumpAndSettle();

          expect(repository.myPostsCalls, callsBefore + 1);
          expect(find.textContaining('Deleted reply'), findsNothing);
          expect(
            cubit.state.visiblePosts.single.lastMessageExcerpt,
            'Previous reply',
          );
          expect(find.textContaining('Previous reply'), findsNothing);
          expect(
            (archived ? cubit.state.archive : cubit.state.active).single.id,
            'Pa',
          );

          // Removing the remaining reply falls back to the root.
          repository.posts = [post(null)];
          await tester.runAsync(() async {
            deleted('previous-reply');
            await _settle();
          });
          await tester.pumpAndSettle();
          expect(repository.myPostsCalls, callsBefore + 2);
          expect(cubit.state.visiblePosts.single.lastMessageExcerpt, isNull);
          expect(find.textContaining('Previous reply'), findsNothing);
          expect(find.textContaining('Root message'), findsOneWidget);
        },
      );
    }

    testWidgets(
      'Active keeps pinned Posts above live Posts and Archive shows archived Posts',
      (
        tester,
      ) async {
        repository.posts = [
          _post('Pquiet', expiresAt: _ago(const Duration(days: 6))),
          _post('Pnow_old', lastActivityAt: _ago(const Duration(hours: 4))),
          _post('Pnow_new', lastActivityAt: _ago(const Duration(minutes: 9))),
          _post(
            'Ppinned',
            lastActivityAt: _ago(const Duration(days: 9)),
            pinnedAt: _ago(const Duration(hours: 1)),
          ),
        ];
        await pumpTab(tester);

        double top(Finder f) => tester.getTopLeft(f.first).dy;
        expect(
          postFeedEntries(),
          findsNWidgets(3),
        );
        expect(top(rowOf('Ppinned')), lessThan(top(rowOf('Pnow_new'))));
        expect(top(rowOf('Pnow_new')), lessThan(top(rowOf('Pnow_old'))));
        expect(rowOf('Pquiet'), findsNothing);
        cubit.setFilter(PostsFilter.archived);
        await tester.pumpAndSettle();
        expect(
          postFeedEntries(),
          findsOneWidget,
        );
        expect(rowOf('Pquiet'), findsOneWidget);
        expect(rowOf('Ppinned'), findsNothing);
        expect(rowOf('Pnow_new'), findsNothing);
        expect(rowOf('Pnow_old'), findsNothing);
      },
    );

    testWidgets('Active is empty when only archived Posts exist', (
      tester,
    ) async {
      repository.posts = [
        _post('Pquiet', expiresAt: _ago(const Duration(days: 6))),
      ];
      await pumpTab(tester);

      expect(header('Сейчас'), findsNothing);
      expect(rowOf('Pquiet'), findsNothing);
      expect(find.byType(TenturaEmptyState), findsOneWidget);
      cubit.setFilter(PostsFilter.archived);
      await tester.pumpAndSettle();
      expect(rowOf('Pquiet'), findsOneWidget);
      expect(find.byType(TenturaEmptyState), findsNothing);
    });

    testWidgets(
      'Post feed card lists the author and opening text without the latest reply',
      (
        tester,
      ) async {
        repository.posts = [
          _post(
            'Pa',
            authorName: 'Олег',
            rootExcerpt: 'Кто в субботу на велопрогулку?',
            lastMessageExcerpt: 'Мария: я за, во сколько?',
          ),
        ];
        await pumpTab(tester);

        final row = rowOf('Pa');
        expect(
          find.descendant(of: row, matching: find.textContaining('Олег')),
          findsWidgets,
        );
        expect(
          find.descendant(
            of: row,
            matching: find.textContaining('Кто в субботу на велопрогулку?'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: row,
            matching: find.textContaining('Мария: я за, во сколько?'),
          ),
          findsNothing,
        );
      },
    );

    testWidgets('a muted Post carries the muted icon, others do not', (
      tester,
    ) async {
      repository.posts = [
        _post(
          'Pmuted',
          mutedUntil: _now.add(const Duration(hours: 3)),
        ),
        _post('Ploud'),
      ];
      await pumpTab(tester);

      final mutedIcon = find.byWidgetPredicate(
        (w) =>
            w is Icon &&
            (w.icon == Icons.notifications_off_outlined ||
                w.icon == Icons.notifications_off ||
                w.icon == Icons.notifications_off_rounded),
      );
      expect(
        find.descendant(of: rowOf('Pmuted'), matching: mutedIcon),
        findsOneWidget,
      );
      expect(
        find.descendant(of: rowOf('Ploud'), matching: mutedIcon),
        findsNothing,
      );
    });

    testWidgets('a closed Post shows the «закрыт» marker in «Архив»', (
      tester,
    ) async {
      repository.posts = [
        _post('Pclosed', status: BeaconStatus.closed),
        _post('Popen'),
      ];
      await pumpTab(tester, filter: PostsFilter.archived);

      expect(rowOf('Popen'), findsNothing);
      expect(
        find.descendant(of: rowOf('Pclosed'), matching: find.text('закрыт')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: rowOf('Popen'), matching: find.text('закрыт')),
        findsNothing,
      );
    });

    testWidgets(
      'Post feed card labels unread replies and omits the badge when read',
      (
        tester,
      ) async {
        repository.posts = [
          _post('Punread', unreadCount: 7),
          _post('Pread'),
        ];
        await pumpTab(tester);

        expect(
          find.descendant(
            of: rowOf('Punread'),
            matching: find.byType(TenturaCountBadge),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: rowOf('Punread'), matching: find.text('7 новых')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: rowOf('Pread'),
            matching: find.byType(TenturaCountBadge),
          ),
          findsNothing,
        );
      },
    );

    testWidgets('with no Posts it explains what will appear here', (
      tester,
    ) async {
      repository.posts = const [];
      await pumpTab(tester);

      expect(
        postFeedEntries(),
        findsNothing,
      );
      expect(
        find.text(ruActiveEmptyTitle),
        findsOneWidget,
      );
      expect(header('Сейчас'), findsNothing);
      expect(header('Архив'), findsNothing);
    });

    testWidgets(
      'the empty state offers «Новый пост» when creating is allowed',
      (tester) async {
        repository.posts = const [];
        var created = 0;
        await pumpTab(
          tester,
          view: PostsTabView(
            canCreatePost: true,
            onCreatePost: () => created++,
          ),
        );

        final action = find.text('Новый пост');
        expect(action, findsOneWidget);

        await tester.tap(action);
        await tester.pump();

        expect(created, 1);
      },
    );

    testWidgets('the empty state has no «Новый пост» when creating is not '
        'allowed', (tester) async {
      repository.posts = const [];
      await pumpTab(
        tester,
        view: PostsTabView(canCreatePost: false, onCreatePost: () {}),
      );

      expect(find.text(ruActiveEmptyTitle), findsOneWidget);
      expect(find.text('Новый пост'), findsNothing);
      expect(
        find.text(lookupL10n(const Locale('ru')).postsTabNewPost),
        findsNothing,
      );
    });

    testWidgets('by default the empty-state action follows the Post gate', (
      tester,
    ) async {
      repository.posts = const [];
      await pumpTab(tester, view: PostsTabView(onCreatePost: () {}));

      expect(
        find.text('Новый пост'),
        kPostsEnabled ? findsOneWidget : findsNothing,
      );
    });

    testWidgets('a list with Posts does not show «Новый пост»', (tester) async {
      repository.posts = [_post('Pa')];
      await pumpTab(
        tester,
        view: PostsTabView(canCreatePost: true, onCreatePost: () {}),
      );

      expect(find.text('Новый пост'), findsNothing);
      expect(
        find.text(lookupL10n(const Locale('ru')).postsTabNewPost),
        findsNothing,
      );
    });

    testWidgets(
      'loading a Post replaces the Active empty state with its card',
      (tester) async {
        repository.posts = [];
        await pumpTab(tester);
        expect(find.text(ruActiveEmptyTitle), findsOneWidget);

        repository.posts = [_post('Pa')];
        await tester.runAsync(cubit.fetch);
        await tester.pumpAndSettle();
        expect(rowOf('Pa'), findsOneWidget);
        expect(find.byType(TenturaEmptyState), findsNothing);
      },
    );
  });

  group('A quietly forwarded Post', () {
    late ForwardedItem post;
    late ForwardedItem usual;

    quietGroupTest(
      'is an ordinary row of the Posts screen before and after it is grouped '
      'in Activity, and nothing is grouped there',
      items: () => [post = quietPost(1), usual = usualPost()],
      body: (viewer, group) async {
        void expectPosts(List<ForwardedItem> posts) {
          group.expectNoGroup(reason: 'on the Posts screen');
          final tops = [
            for (final item in posts)
              viewer.tester.getTopLeft(postFeedEntry(item.id)).dy,
          ];
          expect(tops, [...tops]..sort());
          expect(postFeedEntries(), findsNWidgets(posts.length));
        }

        group.expectHeader('Quiet: Alex · 1');
        await group.toggle();
        expect(group.items, [post.id]);

        await viewer.app.followLink('/home/conversations');
        expectPosts([post, usual]);

        await viewer.app.followLink(activityPath);
        post.isQuiet = false;
        viewer.server
          ..hint(RealtimeEntityKind.inboxItem, post.id)
          ..hint(RealtimeEntityKind.notification, accountA.id);
        await viewer.app.settle();
        group.expectNoGroup(reason: 'forwarded as usual now');

        await viewer.app.followLink('/home/conversations');
        expectPosts([post, usual]);
      },
    );
  });
}
