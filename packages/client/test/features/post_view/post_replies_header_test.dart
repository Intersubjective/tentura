import 'dart:convert';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_date_separator.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/post_view/ui/screen/post_view_screen.dart';

import '../beacon_threads/room_cubit_fakes.dart';
import '../beacon_threads/support/chat_surface_finders.dart';
import '../beacon_threads/support/room_hint_wire_harness.dart';
import 'post_chat_without_facts_strip_test.dart'
    show postChatHarnessId, postChatHarnessRootId, pumpPostChatScreen;
import 'support/post_replies_header_finders.dart';

const _viewer = Profile(id: roomHintWireViewerId, displayName: 'Maria');
const _anna = Profile(id: 'Ureplyanna01', displayName: 'Anna');
const _ben = Profile(id: 'Ureplyben001', displayName: 'Ben');
const _first = 'Mreplyfirst1';
const _second = 'Mreplysecond';
const _third = 'Mreplythird1';
const _rootText = 'Ladder for Saturday';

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
}) async {
  final server = RoomHintWireServer()
    ..messageRows = [
      _row(postChatHarnessRootId, _rootText, 0, author: _viewer),
      ...replies,
    ];
  final wire = (await tester.runAsync(() => RoomHintWire.start(server)))!;
  addTearDown(() => tester.runAsync(wire.close));
  final repository = RoomOverRealHintWireRepository(wire.repository);
  addTearDown(repository.dispose);
  final room = await pumpPostChatScreen(
    tester,
    facts: FakeBeaconFactCardRepository(),
    roomRepository: repository,
    viewer: _viewer,
    size: const Size(390, 844),
    brightness: brightness,
    locale: locale,
  );
  await _waitForRows(tester, room, server.messageRows);
  expect(server.queried, contains('RoomMessageList'));
  expect(find.byType(PostViewScreen), findsOneWidget);
  expect(find.byType(PostRootPinCard), findsOneWidget);
  expect(messageTile(postChatHarnessRootId), findsNothing);
  return (room: room, wire: wire, server: server);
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
  group('Post Details:', () {
    for (final (locale, title, emptyLabel, hint) in [
      (
        'en',
        'Replies',
        'No replies yet',
        RegExp(r'^Start the conversation below\.$'),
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
          await _openPost(tester, [], locale: Locale(locale));
          expectPostRepliesHeader(tester, title: title, replyCount: 0);
          expect(find.byType(RoomMessageTile), findsNothing);
          final empty = find.text(emptyLabel);
          final prompt = find.textContaining(hint);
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
        },
      );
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
