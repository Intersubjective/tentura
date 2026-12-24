import 'dart:convert';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_date_separator.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/inbox/data/repository/posts_repository.dart';
import 'package:tentura/features/post_view/ui/screen/post_view_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';

import '../../support/phone_surface.dart';
import '../beacon_threads/room_cubit_fakes.dart';
import '../beacon_threads/support/chat_surface_finders.dart';
import '../beacon_threads/support/room_hint_wire_harness.dart';
import '../inbox/posts_tab_wire_test_support.dart' show myPostsWireRow;
import 'post_chat_without_facts_strip_test.dart'
    show postChatHarnessId, postChatHarnessRootId, pumpPostChatScreen;
import 'support/post_replies_header_finders.dart';
import 'support/post_viewport_expectations.dart';

const _viewer = Profile(id: roomHintWireViewerId, displayName: 'Maria');
const _anna = Profile(id: 'Ureplyanna01', displayName: 'Anna');
const _ben = Profile(id: 'Ureplyben001', displayName: 'Ben');
const _first = 'Mreplyfirst1';
const _second = 'Mreplysecond';
const _third = 'Mreplythird1';
const _rootText = 'Ladder for Saturday';
final _pastDeadline = DateTime.utc(2026, 11, 14, 11);
const _system = Profile();
const _expiryHintEn = 'This post has expired. Replies are read-only.';
const _expiryHintRu =
    'Срок действия поста истёк. Ответы доступны только для чтения.';
const _closeReasons = ['expired', 'closedByAuthor', 'budded'];

Map<String, dynamic> _closeNotice(String reason) => {
  ..._row('Mclosed00001', '', 0, author: _system),
  'createdAt': _pastDeadline.toIso8601String(),
  'systemMessageKind': BeaconRoomSystemMessageKind.postClosed,
  'systemPayloadJson': jsonEncode({
    'reason': reason,
    if (reason == 'budded') ...{
      'childBeaconId': 'Bchild000001',
      'title': 'Find a ladder',
    },
  }),
};

Finder get _closedNotice => find.byKey(const Key('Room.PostClosedNotice'));
Finder get _archivedHint => find.byKey(const Key('Room.PostArchivedHint'));

void _expectReadOnlyHint(WidgetTester tester, String copy) {
  expect(_archivedHint.hitTestable(), findsOneWidget);
  expect(tester.widget<Text>(_archivedHint).data, copy);
  expect(find.byType(TextField), findsNothing);
}

Map<String, dynamic> _row(
  String id,
  String body,
  int minute, {
  Profile author = _anna,
}) => {
  ...roomHintWireMessageRow(
    id: id,
    authorId: author.id,
    authorTitle: author.displayName,
    body: body,
    createdAt: DateTime(2026, 11, 13, 10, minute).toUtc().toIso8601String(),
  ),
  'beaconId': postChatHarnessId,
};

Finder _sender(String id, Profile author) => find.descendant(
  of: messageTile(id),
  matching: find.text(author.displayName),
);

Future<({RoomCubit room, RoomHintWire wire, RoomHintWireServer server})>
_openPost(
  WidgetTester tester,
  List<Map<String, dynamic>> replies, {
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  BeaconStatus status = BeaconStatus.open,
  DateTime? expiresAt,
  int? serverReplyCount,
  bool rootOnPage = true,
  Size? size = const Size(390, 844),
  String? rootBodyWithPhoto,
}) async {
  final server = RoomHintWireServer()
    ..messageRows = [
      if (rootOnPage)
        {
          ..._row(
            postChatHarnessRootId,
            rootBodyWithPhoto ?? _rootText,
            0,
            author: _viewer,
          ),
          if (rootBodyWithPhoto != null)
            'attachmentsJson': jsonEncode([
              {
                'id': 'Aroutephoto01',
                'kind': BeaconRoomMessageAttachmentKind.image,
                'position': 0,
                'mime': 'image/jpeg',
                'fileName': 'Bike route.jpg',
                'sizeBytes': 2400,
                'imageId': 'Iroutephoto01',
                'imageAuthorId': _viewer.id,
                'width': 400,
                'height': 300,
              },
            ]),
        },
      ...replies,
    ];
  if (serverReplyCount != null) {
    server.postSummaryRow = {
      ...myPostsWireRow(
        id: postChatHarnessId,
        excerpt: _rootText,
        lastActivityAt: DateTime.parse(
          server.messageRows.last['createdAt'] as String,
        ),
        isAuthor: true,
        status: status.smallintValue,
        expiresAt: expiresAt,
      ),
      'authorName': _viewer.displayName,
      'replyCount': serverReplyCount,
      'lastMessageIsRoot': replies.isEmpty,
    };
  }
  final wire = (await tester.runAsync(() => RoomHintWire.start(server)))!;
  addTearDown(() => tester.runAsync(wire.close));
  final repository = RoomOverRealHintWireRepository(wire.repository);
  addTearDown(repository.dispose);
  final room = await pumpPostChatScreen(
    tester,
    facts: FakeBeaconFactCardRepository(),
    roomRepository: repository,
    viewer: _viewer,
    size: size,
    postsRepository: serverReplyCount == null
        ? null
        : PostsRepository(wire.remote),
    postStatus: status,
    postExpiresAt: expiresAt,
    brightness: brightness,
    locale: locale,
  );
  await _waitForRows(tester, room, server.messageRows);
  expect(server.queried, contains('RoomMessageList'));
  expect(find.byType(PostViewScreen), findsOneWidget);
  if (rootBodyWithPhoto != null) {
    final root = room.state.messages.singleWhere(
      (message) => message.id == postChatHarnessRootId,
    );
    expect(root.attachments.single.imageId, 'Iroutephoto01');
  } else {
    expect(find.byType(PostRootPinCard), findsOneWidget);
  }
  expect(messageTile(postChatHarnessRootId), findsNothing);
  if (serverReplyCount != null) {
    expect(server.queried, contains('PostSummary'));
  }
  return (room: room, wire: wire, server: server);
}

Future<int> _feedReplyCount(WidgetTester tester, RoomHintWire wire) async {
  final posts = await tester.runAsync(PostsRepository(wire.remote).myPosts);
  return posts!.singleWhere((post) => post.id == postChatHarnessId).replyCount;
}

Future<void> _waitForRows(
  WidgetTester tester,
  RoomCubit room,
  List<Map<String, dynamic>> rows,
) async {
  final ids = rows.map((row) => row['id']).toSet();
  Set<String> loadedIds() => room.state.messages.map((row) => row.id).toSet();
  for (var i = 0; i < 80 && !loadedIds().containsAll(ids); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
  expect(loadedIds(), containsAll(ids));
  expect(tester.takeException(), isNull);
}

void _expectOneLineBubble(WidgetTester tester, String id, String text) {
  final bubble = messageBubble(id);
  final body = find.descendant(
    of: bubble,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is RichText &&
          widget.text.toPlainText(includePlaceholders: false) == text,
      description: 'reply paragraph "$text"',
    ),
  );
  final paragraph = tester.widget<RichText>(body);
  // Measure just the text, not the inline placeholder carrying time/ticks.
  final painter = TextPainter(
    text: TextSpan(text: text, style: paragraph.text.style),
    textDirection: paragraph.textDirection,
    textScaler: paragraph.textScaler,
    locale: paragraph.locale,
  )..layout(maxWidth: tester.getSize(body).width);
  addTearDown(painter.dispose);
  expect(painter.computeLineMetrics(), hasLength(1));
  expect(tester.getSize(bubble).height, closeTo(painter.height + 2 * 12, 0.5));
}

void main() {
  group('Long Post on a short phone:', () {
    for (final language in ['en', 'ru']) {
      for (final replyCount in [0, 3]) {
        testWidgets('the reply field can be seen and focused ($language, '
            '$replyCount replies)', (tester) async {
          await _openPost(
            tester,
            [
              if (replyCount != 0) ...[
                _row(_first, 'Ladder ready', 1),
                _row(_second, 'Can bring it', 3),
                _row(_third, 'See you there', 4, author: _viewer),
              ],
            ],
            locale: Locale(language),
            size: shortPostViewport,
            rootBodyWithPhoto: postWithPhotoBody,
          );
          await focusPostReply(tester, shortPostViewport);
          await expectFocusedPostHeaderCollapsesOrScrolls(tester);
        });
      }
    }

    testWidgets('resizing for the keyboard keeps the focused draft', (
      tester,
    ) async {
      resizePostViewport(tester, phonePostViewport);
      addTearDown(tester.view.resetPhysicalSize);
      await _openPost(
        tester,
        [],
        locale: const Locale('ru'),
        size: null,
        rootBodyWithPhoto: postForKeyboardResizeBody,
      );
      await expectDraftSurvivesViewportResize(tester);
    });

    testWidgets(
      'scroll to the end of the Post without losing the reply field',
      (
        tester,
      ) async {
        await _openPost(
          tester,
          [],
          locale: const Locale('ru'),
          size: shortPostViewport,
          rootBodyWithPhoto: postWithPhotoBody,
        );
        await expectPostReadableWithReplyVisible(tester);
      },
    );
  });

  group('Post Details:', () {
    for (final (locale, title, emptyLabel, hint) in [
      (
        'en',
        'Replies',
        'No replies yet',
        L10nEn().postRoomEmptyRepliesHint,
      ),
      // The plan specifies the intent, but not a literal RU translation.
      (
        'ru',
        'Ответы',
        'Ответов пока нет',
        RegExp(
          r'^(?=.*(?:начн|напиш|ответ|обсужден))(?=.*ниже).+$',
          caseSensitive: false,
        ),
      ),
    ]) {
      testWidgets(
        'an open Post invites the first reply below Replies ($locale)',
        (tester) async {
          await _openPost(
            tester,
            [],
            locale: Locale(locale),
            size: locale == 'ru' ? kPhoneSurface : const Size(390, 844),
          );
          expectPostRepliesHeader(tester, title: title, replyCount: 0);
          expect(find.byType(RoomMessageTile), findsNothing);
          final empty = find.text(emptyLabel);
          final prompt = switch (hint) {
            final String copy => find.text(copy),
            final RegExp pattern => find.textContaining(pattern),
            _ => throw StateError('Expected localized copy or a pattern'),
          };
          expect(empty, findsOneWidget);
          expect(prompt, findsOneWidget);
          expect(
            tester.getTopLeft(empty).dy,
            greaterThan(tester.getTopLeft(find.text(title)).dy),
          );
          expect(
            tester.getTopLeft(prompt).dy,
            greaterThan(tester.getTopLeft(empty).dy),
          );
          expect(find.byType(TextField), findsOneWidget);
          if (locale == 'en') {
            expect(
              find.textContaining(
                RegExp('conversation', caseSensitive: false),
                findRichText: true,
              ),
              findsNothing,
            );
          }
        },
      );
    }
  });

  group('Post reply totals', () {
    for (final reason in _closeReasons) {
      testWidgets('a closing notice is not a reply ($reason)', (tester) async {
        final (:wire, room: _, server: _) = await _openPost(
          tester,
          [_closeNotice(reason)],
          status: BeaconStatus.closed,
          expiresAt: _pastDeadline,
          serverReplyCount: 0,
        );

        expect(_closedNotice, findsOneWidget);
        final feedCount = await _feedReplyCount(tester, wire);
        expect(feedCount, 0);
        expectPostRepliesHeader(
          tester,
          title: 'Replies',
          replyCount: feedCount,
        );
      });
    }

    for (final (label, marker) in [
      ('public fact pin', BeaconRoomSemanticMarker.pinFactPublic),
      ('room fact pin', BeaconRoomSemanticMarker.pinFactPrivate),
      ('fact edit', BeaconRoomSemanticMarker.factEdited),
      ('fact unpin', BeaconRoomSemanticMarker.factUnpinned),
      ('fact copy', BeaconRoomSemanticMarker.factsBrought),
    ]) {
      testWidgets('a $label activity line is not a reply', (tester) async {
        final (:wire, room: _, server: _) = await _openPost(
          tester,
          [
            _row(_first, 'Ladder ready', 1),
            _row(_second, 'Can bring it', 3),
            {..._row(_third, 'Fact activity', 4), 'semanticMarker': marker},
          ],
          serverReplyCount: 2,
        );

        expect(messageTile(_first), findsOneWidget);
        expect(messageTile(_second), findsOneWidget);
        final feedCount = await _feedReplyCount(tester, wire);
        expect(feedCount, 2);
        expectPostRepliesHeader(
          tester,
          title: 'Replies',
          replyCount: feedCount,
        );
      });
    }

    testWidgets('the header includes replies outside the first page', (
      tester,
    ) async {
      // RoomMessageList sends the 50 newest rows. The opening message and
      // five older replies are absent from this response, not from the Post.
      const pageSize = 50;
      const total = pageSize + 5;
      final (:room, :wire, server: _) = await _openPost(
        tester,
        [
          for (var i = 6; i <= total; i++)
            _row('Mreply${i.toString().padLeft(6, '0')}', 'Reply $i', i),
        ],
        rootOnPage: false,
        serverReplyCount: total,
      );

      // The room opens at the latest replies; reveal the heading using
      // the pinned opening excerpt without loading any more messages.
      final collapsedRoot = find.byKey(const Key('PostRootPinCard.collapsed'));
      if (collapsedRoot.evaluate().isNotEmpty) {
        await tester.tap(collapsedRoot);
        await tester.pumpAndSettle();
      }
      expect(room.state.messages, hasLength(pageSize));
      final feedCount = await _feedReplyCount(tester, wire);
      expect(feedCount, total);
      expectPostRepliesHeader(tester, title: 'Replies', replyCount: feedCount);
    });
  });

  group('Post read-only composer notice', () {
    for (final (language, copy) in [
      ('en', _expiryHintEn),
      ('ru', _expiryHintRu),
    ]) {
      testWidgets('explains natural expiry after reopening ($language)', (
        tester,
      ) async {
        await _openPost(
          tester,
          [_closeNotice('expired')],
          status: BeaconStatus.closed,
          expiresAt: _pastDeadline,
          locale: Locale(language),
          size: kPhoneSurface,
        );
        expect(_closedNotice, findsOneWidget);
        _expectReadOnlyHint(tester, copy);
      });

      testWidgets('explains natural expiry before the sweep ($language)', (
        tester,
      ) async {
        final (:room, wire: _, server: _) = await _openPost(
          tester,
          [],
          expiresAt: _pastDeadline,
          locale: Locale(language),
          size: kPhoneSurface,
        );
        expect(room.state.beaconStatus, BeaconStatus.open);
        expect(room.state.beaconExpired, isTrue);
        expect(_closedNotice, findsNothing);
        _expectReadOnlyHint(tester, copy);
      });
    }

    for (final reason in ['closedByAuthor', 'budded']) {
      testWidgets('explains archiving rather than expiry ($reason)', (
        tester,
      ) async {
        await _openPost(
          tester,
          [_closeNotice(reason)],
          status: BeaconStatus.closed,
          // Both explicit close paths shorten expiresAt to the close time.
          expiresAt: _pastDeadline,
        );
        expect(_closedNotice, findsOneWidget);
        final l10n = L10n.of(tester.element(_archivedHint))!;
        _expectReadOnlyHint(tester, l10n.postArchivedComposerHint);
      });
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'Three Post replies use a neutral count and compact grouped bubbles in '
      '${brightness.name}',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          await _openPost(tester, [
            _row(_first, 'I have a ladder', 1),
            _row(_second, 'Can bring it', 3),
            _row(_third, 'OK', 4, author: _viewer),
          ], brightness: brightness);

          expect(find.byType(RoomMessageTile).hitTestable(), findsNWidgets(3));
          expect(_sender(_first, _anna), findsOneWidget);
          expect(_sender(_second, _anna), findsNothing);
          _expectOneLineBubble(tester, _third, 'OK');

          // The touch target is exposed before any gesture, including hover.
          final actions = find
              .descendant(
                of: messageTile(_first),
                matching: find.bySemanticsLabel("Actions for Anna's reply"),
              )
              .hitTestable();
          expect(actions, findsOneWidget);
          final bubble = tester.getRect(messageBubble(_first));
          final button = tester.getRect(actions);
          final direction = Directionality.of(tester.element(actions));
          final gap = direction == TextDirection.ltr
              ? button.left - bubble.right
              : bubble.left - button.right;
          expect(gap.abs(), lessThanOrEqualTo(8));

          expectPostRepliesHeader(tester, title: 'Replies', replyCount: 3);
        } finally {
          semantics.dispose();
        }
      },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
    );
  }

  testWidgets(
    'Post replies show sender names at five minutes and when the author changes',
    (tester) async {
      // Load all three together so the author change is tested between
      // adjacent incoming replies, not across a live-arrival boundary or
      // on the viewer's own bubble (which does not show a sender name).
      await _openPost(tester, [
        _row(_first, 'Ladder ready', 1),
        _row(_second, 'Can bring it', 6),
        _row(_third, 'Thank you', 7, author: _ben),
      ]);

      expect(_sender(_first, _anna).hitTestable(), findsOneWidget);
      expect(
        _sender(_second, _anna).hitTestable(),
        findsOneWidget,
        reason: 'Anna is named again exactly five minutes after her last reply',
      );
      expect(
        _sender(_third, _ben).hitTestable(),
        findsOneWidget,
        reason: 'Ben is named even though he replies one minute after Anna',
      );
      expectPostRepliesHeader(tester, title: 'Replies', replyCount: 3);
    },
  );

  testWidgets('A Post date pill is borderless and is not an action', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      await _openPost(tester, [_row(_first, 'Ladder ready', 1)]);
      final day = find.byType(RoomDateSeparator);
      final dateText = find.descendant(of: day, matching: find.byType(Text));
      expect(dateText.hitTestable(), findsOneWidget);
      expectBorderlessPostDatePill(tester, day);
      final node = tester.getSemantics(dateText);
      expect(node.label, contains(tester.widget<Text>(dateText).data));
      expect(node.flagsCollection.isButton, isFalse);
      expect(
        node.getSemanticsData().hasAction(SemanticsAction.tap),
        isFalse,
        reason: 'Assistive technology must not offer a tap action on the date',
      );
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('A root-only Post shows the Replies heading without a count', (
    tester,
  ) async {
    await _openPost(tester, []);
    expect(find.byType(RoomMessageTile), findsNothing);
    expect(find.text('No replies yet'), findsOneWidget);
    expectPostRepliesHeader(tester, title: 'Replies', replyCount: 0);
  });

  testWidgets('An open Post updates its Replies count when a reply arrives', (
    tester,
  ) async {
    final (:room, :wire, :server) = await _openPost(tester, [
      _row(_first, 'I have a ladder', 1),
      _row(_second, 'I can bring it', 6),
    ]);
    expect(_sender(_first, _anna), findsOneWidget);
    expect(_sender(_second, _anna), findsOneWidget);
    expect(messageTile(_third), findsNothing);
    final openScreen = tester.element(find.byType(PostViewScreen));
    List<String?> badgeLabels() => tester
        .widgetList<Text>(
          find.descendant(of: postRepliesBadge, matching: find.byType(Text)),
        )
        .map((text) => text.data)
        .toList();
    final initialLabels = badgeLabels();

    server.messageRows.add(_row(_third, 'Thank you', 7, author: _ben));
    await tester.runAsync(() async {
      wire.socket.frames.add(
        jsonEncode({
          'type': 'subscription',
          'path': 'entity_changes',
          'payload': {
            'entity': 'room_message',
            'id': postChatHarnessId,
            'event': 'insert',
            'actor_user_id': _ben.id,
            'message_id': _third,
          },
        }),
      );
    });
    await _waitForRows(tester, room, server.messageRows);

    expect(tester.element(find.byType(PostViewScreen)), same(openScreen));
    expect(messageTile(_third).hitTestable(), findsOneWidget);
    expect(_sender(_third, _ben), findsOneWidget);
    expect(
      [initialLabels, badgeLabels()],
      [
        ['2'],
        ['3'],
      ],
    );
  });

  testWidgets(
    'Russian Post replies show a localized count heading and author action label',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await _openPost(tester, [
          _row(_first, 'Принесу лестницу', 1),
        ], locale: const Locale('ru'));
        expect(
          find
              .descendant(
                of: messageTile(_first),
                matching: find.bySemanticsLabel('Действия с ответом: Anna'),
              )
              .hitTestable(),
          findsOneWidget,
        );
        expectPostRepliesHeader(tester, title: 'Ответы', replyCount: 1);
      } finally {
        semantics.dispose();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );
}
