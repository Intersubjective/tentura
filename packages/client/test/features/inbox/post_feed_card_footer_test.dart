import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/app/router/root_router.dart' show PostViewRouteArgs;
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/inbox/data/repository/posts_repository.dart';
import 'package:tentura/features/inbox/domain/entity/post_participant_preview.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/ui/widget/post_conversation_participants_copy.dart';
import 'package:tentura/features/post_view/ui/widget/post_participants_list.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/alignment_expectations.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';

import 'post_feed_card_test_support.dart';
import 'posts_tab_wire_test_support.dart';
import '../../support/unread_marker_expectations.dart';
import '../../support/count_badge_expectations.dart';

const _postId = 'Bpostparticipants01';

PostSummary _summary({
  int participantCount = 0,
  int notOpenedCount = 0,
  int myDeclinedForwardCount = 0,
  List<PostParticipantPreview> previewParticipants = const [],
}) => PostSummary(
  id: _postId,
  authorId: 'Uauthor',
  authorName: 'Алиса',
  lastActivityAt: DateTime.utc(2026, 11, 4),
  participantCount: participantCount,
  notOpenedCount: notOpenedCount,
  myDeclinedForwardCount: myDeclinedForwardCount,
  previewParticipants: previewParticipants,
);

Future<void> _pumpRow(
  WidgetTester tester, {
  required PostSummary post,
  required Locale locale,
  VoidCallback? onOpen,
  ThemeData? theme,
}) async {
  await usePhoneSurface(tester);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: TenturaResponsiveScope(
          child: postCardList(
            post,
            now: DateTime.utc(2026, 11, 4),
            onOpen: onOpen,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _pumpRowAt(
  WidgetTester tester, {
  required PostSummary post,
  required Locale locale,
  required Size size,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: TenturaResponsiveScope(
          child: postCardList(
            post,
            now: DateTime.utc(2026, 11, 4),
            onOpen: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Map<String, dynamic> _wireRow({
  int participantCount = 2,
  int notOpenedCount = 1,
  int myDeclinedForwardCount = 1,
  bool isAuthor = true,
}) => {
  '__typename': 'v2_PostSummary',
  'id': _postId,
  'authorId': 'Uauthor',
  'authorName': 'Alice',
  'authorAvatar': '',
  'forwardedByName': null,
  'rootImageUrl': null,
  'rootImageUrls': <String>[],
  'rootImageCount': 0,
  'rootExcerpt': 'Weekend hike',
  'lastMessageExcerpt': null,
  'lastMessageIsRoot': true,
  'lastMessageAt': null,
  'lastActivityAt': '2026-11-04T12:00:00.000Z',
  'pinnedAt': null,
  'mutedUntil': null,
  'mutedForever': false,
  'unreadCount': 0,
  'participantCount': participantCount,
  'notOpenedCount': notOpenedCount,
  'myDeclinedForwardCount': myDeclinedForwardCount,
  'previewParticipants': [
    {
      '__typename': 'v2_PostParticipantPreview',
      'id': 'Upeer1',
      'displayName': 'Борис',
      'avatar': '',
    },
    {
      '__typename': 'v2_PostParticipantPreview',
      'id': 'Upeer2',
      'displayName': 'Вера',
      'avatar': '',
    },
  ],
  'isAuthor': isAuthor,
  'status': 0,
  'expiresAt': null,
};

const _viewerId = 'Uviewer';

/// A `BeaconParticipantList` wire row for the same Post.
Map<String, dynamic> _participantRow({
  required String userId,
  required String title,
  required bool opened,
  int role = BeaconParticipantRoleBits.addressee,
}) => {
  '__typename': 'v2_BeaconParticipantRow',
  'id': 'p-$userId',
  'beaconId': _postId,
  'userId': userId,
  'userTitle': title,
  'userHandle': null,
  'userHasPicture': false,
  'userPicHeight': 0,
  'userPicWidth': 0,
  'userBlurHash': '',
  'userImageId': '',
  'role': role,
  'status': 0,
  'roomAccess': RoomAccessBits.admitted,
  'offerNote': null,
  'nextMoveText': null,
  'nextMoveStatus': null,
  'nextMoveSource': null,
  'linkedMessageId': null,
  'lastSeenRoomAt': opened ? '2026-11-04T10:00:00.000Z' : null,
  'opened': opened,
  'helpType': null,
  'roleLabel': null,
  'broughtById': null,
  'broughtBy': null,
  'broughtHow': null,
  'createdAt': '2026-11-04T10:00:00.000Z',
  'updatedAt': '2026-11-04T10:00:00.000Z',
};

/// The first n in 0..50 for which [text] of n is on screen.
int? _shownCount(String Function(int) text) {
  for (var n = 0; n <= 50; n++) {
    if (find.text(text(n)).evaluate().isNotEmpty) return n;
  }
  return null;
}

Future<PostSummary> _loadFooterPost({
  required int otherPeople,
  required int replies,
  required int unread,
  required int previews,
  int notOpened = 0,
  bool muted = false,
  bool isAuthor = false,
}) async {
  late PostSummary post;
  await withRemoteWire(
    {
      'MyPosts': {
        '__typename': 'query_root',
        'myPosts': [
          _wireRow(
              participantCount: otherPeople,
              notOpenedCount: notOpened,
              myDeclinedForwardCount: 0,
              isAuthor: isAuthor,
            )
            // Deliberately independent of unreadCount: read replies still count.
            ..['replyCount'] = replies
            ..['unreadCount'] = unread
            ..['mutedForever'] = muted
            ..['previewParticipants'] = [
              for (var index = 0; index < previews; index++)
                {
                  '__typename': 'v2_PostParticipantPreview',
                  'id': 'Upeer$index',
                  'displayName': 'Peer $index',
                  'avatar': '',
                },
            ],
        ],
      },
    },
    <WireSent>[],
    (remote) async => post = (await PostsRepository(remote).myPosts()).single,
  );
  return post;
}

void registerPostFooterContrast() {
  for (final theme in unreadMarkerThemes) {
    testWidgets(
      'Unread marker: the Post footer shows two new replies in accent colors in ${theme.brightness.name}',
      (tester) async {
        const locale = Locale('ru');
        final post = await tester.runAsync(
          () => _loadFooterPost(
            otherPeople: 1,
            replies: 3,
            unread: 2,
            previews: 0,
          ),
        );
        await _pumpRow(tester, post: post!, locale: locale, theme: theme);
        final label = lookupL10n(locale).postCardNewReplies(2);
        final badge = countBadgeWithLabel(label);
        expect(tester.takeException(), isNull);
        expectUnreadMarker(
          tester,
          badge,
          label: label,
          surfaces: [tester.element(badge).tt.card],
        );
      },
    );
  }
}

void main() {
  testWidgets(
    'Post cards keep feed order, Open destination and inline footer baselines',
    (tester) async {
      await tester.runAsync(loadBundledBodyFont);
      final now = DateTime.now();
      final rows = [
        for (final (index, excerpt) in ['Garden tools', 'Spare ladder'].indexed)
          myPostsWireRow(
              id: 'Bpost0000000$index',
              excerpt: excerpt,
              lastActivityAt: now.subtract(Duration(hours: index + 1)),
            )
            ..['unreadCount'] = 2
            ..['participantCount'] = 1
            ..['replyCount'] = 3,
      ];
      await withPostsTab(
        tester,
        size: const Size(1440, 900),
        locale: const Locale('en'),
        textScale: 1.3,
        wire: PostsTabWire(rows),
        body: (h) async {
          final cards = [
            for (final row in rows) find.byKey(ValueKey(row['id'] as String)),
          ];
          for (final (i, card) in cards.indexed) {
            expect(
              find.descendant(
                of: card,
                matching: find.text(rows[i]['rootExcerpt'] as String),
              ),
              findsOneWidget,
            );
          }
          final first = tester.getRect(cards.first);
          final second = tester.getRect(cards.last);
          expect(second.top - first.bottom, closeTo(12, .01));
          final l10n = L10n.of(tester.element(cards.last))!;
          final unread = find.descendant(
            of: cards.last,
            matching: find.text(l10n.postCardNewReplies(2)),
          );
          final counts = find.descendant(
            of: cards.last,
            matching: find.text('2 people · 3 replies'),
          );
          final open = find.descendant(
            of: cards.last,
            matching: find.text(l10n.postCardOpen),
          );
          await tester.tap(open);
          await tester.pump();
          expect(
            (h.router.pushed.single.args! as PostViewRouteArgs).id,
            rows.last['id'],
          );
          expect(
            firstBaseline(tester, unread),
            closeTo(firstBaseline(tester, counts), .5),
          );
        },
      );
    },
  );

  group('Post feed card footer', () {
    testWidgets(
      'Unread marker: distinguishes the new reply accent from reply and people totals and mute',
      (tester) async {
        final unread = await tester.runAsync(
          () => _loadFooterPost(
            otherPeople: 1,
            replies: 3,
            unread: 1,
            previews: 0,
            muted: true,
          ),
        );
        final read = await tester.runAsync(
          () => _loadFooterPost(
            otherPeople: 1,
            replies: 3,
            unread: 0,
            previews: 0,
          ),
        );
        const locale = Locale('en');
        final badge = find.byType(TenturaCountBadge);
        final muted = find.byWidgetPredicate(
          (w) =>
              w is Icon &&
              const [
                Icons.notifications_off,
                Icons.notifications_off_outlined,
                Icons.notifications_off_rounded,
                Icons.notifications_off_sharp,
              ].contains(w.icon),
        );

        await _pumpRow(tester, post: unread!, locale: locale);
        expect(
          find.text('2 people · 3 replies', findRichText: true),
          findsOneWidget,
        );
        expect(badge, findsOneWidget);
        expect(
          find.descendant(of: badge, matching: find.text('1 new')),
          findsOneWidget,
        );
        final scheme = Theme.of(tester.element(badge)).colorScheme;
        final fill = paintedMarkerFill(tester, badge);
        expect(muted, findsOneWidget);

        await _pumpRow(tester, post: read!, locale: locale);
        expect(
          find.text('2 people · 3 replies', findRichText: true),
          findsOneWidget,
        );
        expect(badge, findsNothing);
        expect(find.text('0 new'), findsNothing);
        expect(muted, findsNothing);
        expect(fill, scheme.primary);
      },
    );

    for (final previewCount in [5, 0]) {
      testWidgets(
        'shows the totals with $previewCount participant previews and at most four faces',
        (tester) async {
          final post = await tester.runAsync(
            () => _loadFooterPost(
              otherPeople: 5,
              replies: 3,
              unread: 0,
              previews: previewCount,
            ),
          );
          await _pumpRowAt(
            tester,
            post: post!,
            locale: const Locale('en'),
            size: const Size(800, 667),
          );
          final people = find.text('6 people · 3 replies', findRichText: true);
          expect(people, findsOneWidget);
          final stack = find.byType(TenturaAvatarStack);
          if (previewCount == 0) {
            expect(stack, findsNothing);
          } else {
            expect(stack, findsOneWidget);
            expect(
              find.descendant(of: stack, matching: find.byType(TenturaAvatar)),
              findsNWidgets(4),
            );
            expect(
              tester.getRect(stack).right,
              lessThanOrEqualTo(tester.getRect(people).left),
            );
          }
        },
      );
    }
  });

  group('Post feed card localized footer', () {
    for (final (notOpened, line) in [
      (0, '6 человек · 3 ответа'),
      (3, '6 человек · 3 ответа · 3 не открыли'),
    ]) {
      testWidgets(
        'on a phone the faces stand before «$line» and add no height',
        (tester) async {
          await tester.runAsync(loadBundledBodyFont);
          tester.view
            ..physicalSize = kPhoneSurface
            ..devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          Future<double> cardHeight({required int previews}) async {
            final post = await tester.runAsync(
              () => _loadFooterPost(
                otherPeople: 5,
                replies: 3,
                unread: 0,
                notOpened: notOpened,
                previews: previews,
                isAuthor: true,
              ),
            );
            await _pumpRow(tester, post: post!, locale: const Locale('ru'));
            return tester.getSize(find.byType(TenturaTechCard)).height;
          }

          final without = await cardHeight(previews: 0);
          expect(find.byType(TenturaAvatarStack), findsNothing);
          final withFaces = await cardHeight(previews: 4);
          final counts = find.text(line, findRichText: true);
          expect(
            tester.getRect(find.byType(TenturaAvatarStack)).right,
            lessThanOrEqualTo(tester.getRect(counts).left),
          );
          expect(withFaces, without);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('omits empty follow-up segments without losing the totals', (
      tester,
    ) async {
      final post = await tester.runAsync(
        () => _loadFooterPost(
          otherPeople: 3,
          replies: 1,
          unread: 0,
          previews: 0,
          isAuthor: true,
        ),
      );
      await _pumpRow(tester, post: post!, locale: const Locale('en'));
      expect(
        find.text('4 people · 1 reply', findRichText: true),
        findsOneWidget,
      );
      expect(find.textContaining('opened'), findsNothing);
      expect(find.textContaining('declined'), findsNothing);
    });

    testWidgets('includes the viewer in the people total when alone', (
      tester,
    ) async {
      final post = await tester.runAsync(
        () => _loadFooterPost(
          otherPeople: 0,
          replies: 1,
          unread: 0,
          previews: 0,
          isAuthor: true,
        ),
      );
      await _pumpRow(tester, post: post!, locale: const Locale('en'));
      expect(
        find.text('1 person · 1 reply', findRichText: true),
        findsOneWidget,
      );
      expect(find.byType(TenturaAvatarStack), findsNothing);
    });

    testWidgets('tapping the non-button footer content opens the post once', (
      tester,
    ) async {
      final post = await tester.runAsync(
        () => _loadFooterPost(
          otherPeople: 2,
          replies: 3,
          unread: 0,
          previews: 0,
        ),
      );
      var opens = 0;
      await _pumpRow(
        tester,
        post: post!,
        locale: const Locale('en'),
        onOpen: () => opens++,
      );
      final totals = find
          .text('3 people · 3 replies', findRichText: true)
          .hitTestable();
      expect(totals, findsOneWidget);
      await tester.tap(totals);
      await tester.pump();
      expect(opens, 1);
    });
  });

  group('Shared post participant copy', () {
    test(
      'MyPosts maps forward, open and decline counts to the shared copy helper',
      () async {
        await withRemoteWire(
          {
            'MyPosts': {
              '__typename': 'query_root',
              'myPosts': [_wireRow()],
            },
          },
          <WireSent>[],
          (remote) async {
            final post = (await PostsRepository(remote).myPosts()).single;
            expect(post.participantCount, 2);
            expect(post.notOpenedCount, 1);
            expect(post.myDeclinedForwardCount, 1);
            final en = lookupL10n(const Locale('en'));
            expect(
              postConversationParticipantsLine(en, post),
              "3 people · 1 hasn't opened · 1 declined",
            );
          },
        );
      },
    );

    final en = lookupL10n(const Locale('en'));
    final ru = lookupL10n(const Locale('ru'));

    test('a four-member Post reads as four people, viewer included', () {
      // Server counts the other three members; one of them has not opened.
      final post = _summary(participantCount: 3, notOpenedCount: 1);
      expect(
        postConversationParticipantsLine(en, post),
        "4 people · 1 hasn't opened",
      );
      expect(
        postConversationParticipantsLine(ru, post),
        '4 человека · 1 не открыл',
      );
    });

    test('a Post with nobody else still reads Only you', () {
      final post = _summary();
      expect(postConversationParticipantsLine(en, post), 'Only you');
      expect(postConversationParticipantsLine(ru, post), 'Только вы');
    });

    test('plural forms follow the viewer-inclusive count', () {
      expect(
        postConversationParticipantsLine(en, _summary(participantCount: 1)),
        '2 people',
      );
      expect(
        postConversationParticipantsLine(ru, _summary(participantCount: 1)),
        '2 человека',
      );
      expect(
        postConversationParticipantsLine(ru, _summary(participantCount: 4)),
        '5 человек',
      );
      expect(
        postConversationParticipantsLine(ru, _summary(participantCount: 20)),
        '21 человек',
      );
    });
  });

  group('Post feed card member totals', () {
    for (final sample in [
      (
        locale: const Locale('en'),
        size: const Size(1280, 800),
        line: '4 people · 3 replies',
        replies: '3 replies',
      ),
      (
        locale: const Locale('ru'),
        size: kPhoneSurface,
        line: '4 человека · 3 ответа',
        replies: '3 ответа',
      ),
    ]) {
      testWidgets(
        'the card of a four-member Post reads four people '
        '(${sample.locale.languageCode} '
        '${sample.size.width.toInt()}×${sample.size.height.toInt()})',
        (tester) async {
          // Real MyPosts wire for a non-author viewer of a four-member Post.
          late PostSummary post;
          await tester.runAsync(
            () => withRemoteWire(
              {
                'MyPosts': {
                  '__typename': 'query_root',
                  'myPosts': [
                    _wireRow(
                      participantCount: 3,
                      myDeclinedForwardCount: 0,
                      isAuthor: false,
                    )..['replyCount'] = 3,
                  ],
                },
              },
              <WireSent>[],
              (remote) async {
                post = (await PostsRepository(remote).myPosts()).single;
              },
            ),
          );
          await _pumpRowAt(
            tester,
            post: post,
            locale: sample.locale,
            size: sample.size,
          );

          expect(find.text(sample.line, findRichText: true), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
    for (final sample in [
      (
        locale: const Locale('en'),
        size: const Size(1280, 800),
        line: '4 people · 3 replies',
        replies: '3 replies',
      ),
      (
        locale: const Locale('ru'),
        size: kPhoneSurface,
        line: '4 человека · 3 ответа',
        replies: '3 ответа',
      ),
    ]) {
      testWidgets(
        'the card counts the same people as the Participants sheet '
        '(${sample.locale.languageCode} '
        '${sample.size.width.toInt()}×${sample.size.height.toInt()})',
        (tester) async {
          // One Post, four members: author Alice, Bob, Carol (not opened)
          // and the viewer. Both reads come off the real wire.
          late PostSummary post;
          late List<BeaconParticipant> members;
          await tester.runAsync(() async {
            final realtime = buildTestRealtimeSync();
            await withRemoteWire(
              {
                'MyPosts': {
                  '__typename': 'query_root',
                  'myPosts': [
                    _wireRow(
                      participantCount: 3,
                      myDeclinedForwardCount: 0,
                      isAuthor: false,
                    )..['replyCount'] = 3,
                  ],
                },
                'BeaconParticipantList': {
                  '__typename': 'query_root',
                  'BeaconParticipantList': [
                    _participantRow(
                      userId: 'Uauthor',
                      title: 'Alice',
                      opened: true,
                      role: BeaconParticipantRoleBits.author,
                    ),
                    _participantRow(userId: 'Ubob', title: 'Bob', opened: true),
                    _participantRow(
                      userId: 'Ucarol',
                      title: 'Carol',
                      opened: false,
                    ),
                    _participantRow(
                      userId: _viewerId,
                      title: 'Eve',
                      opened: false,
                    ),
                  ],
                },
              },
              <WireSent>[],
              (remote) async {
                post = (await PostsRepository(remote).myPosts()).single;
                members = await BeaconThreadsRepository(
                  remote,
                  realtime.port,
                ).fetchParticipants(_postId);
              },
            );
            await realtime.port.dispose();
          });
          final l10n = lookupL10n(sample.locale);

          await tester.binding.setSurfaceSize(sample.size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await tester.pumpWidget(
            MaterialApp(
              theme: TenturaTheme.light(),
              locale: sample.locale,
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: Scaffold(
                body: TenturaResponsiveScope(
                  child: SingleChildScrollView(
                    child: PostParticipantsList(
                      viewerId: _viewerId,
                      participants: members,
                      forwardEdges: const [],
                      onForwardsGraph: () {},
                      peopleTagsEnabled: false,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          final badge = find.descendant(
            of: find.widgetWithText(
              TenturaSectionHeader,
              l10n.labelBeaconTabPeople,
            ),
            matching: find.byType(TenturaCountBadge),
          );
          final sheetPeople = tester.widget<TenturaCountBadge>(badge).count;
          final sheetNotOpened = _shownCount(l10n.postParticipantsUnopened);
          expect(sheetPeople, 4, reason: 'the sheet counts the viewer');
          expect(sheetNotOpened, 1);

          await _pumpRowAt(
            tester,
            post: post,
            locale: sample.locale,
            size: sample.size,
          );
          expect(
            find.text(
              '${l10n.postConversationPeople(sheetPeople)} · '
              '${sample.replies}',
              findRichText: true,
            ),
            findsOneWidget,
            reason: 'the card counts the same people as the sheet',
          );
          expect(
            find.text(sample.line, findRichText: true),
            findsOneWidget,
            reason: 'four members including the viewer, and three replies',
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
