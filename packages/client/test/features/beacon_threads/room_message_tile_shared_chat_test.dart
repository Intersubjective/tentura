import 'dart:convert';

import 'package:flutter/foundation.dart' show SynchronousFuture, setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/components/room_message_bubble_shape.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_date_separator.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_receipt_glyph.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';

import '../../support/message_actions_semantics.dart';
import '../../support/room_message_actions_copy.dart';
import 'support/chat_surface_finders.dart';
import 'support/room_body_harness.dart';

const _ann = Profile(id: 'ann', displayName: 'Ann');
const _ben = Profile(id: 'ben', displayName: 'Ben');
const _viewer = Profile(id: 'me', displayName: 'Me');
final _noon = DateTime(2026, 6, 10, 12);

RoomMessage _message(
  String id, {
  Profile author = _ann,
  String? body,
  DateTime? at,
}) => RoomMessage(
  id: id,
  beaconId: 'b1',
  authorId: author.id,
  author: author,
  body: body ?? 'Reply $id',
  createdAt: at ?? _noon,
);

Future<void> _pumpChat(
  WidgetTester tester,
  List<RoomMessage> messages, {
  Size size = const Size(390, 844),
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  LocalizationsDelegate<L10n>? l10nOverride,
  bool disableAnimations = false,
  bool receipts = false,
}) async {
  // Unmount before replacing the fake account dependencies between scenarios.
  await tester.pumpWidget(const SizedBox.shrink());
  await pumpBeaconRoomBody(
    tester,
    roomState: receipts
        ? roomBodyStateForSenderReceipts(
            myUserId: _viewer.id,
            viewer: _viewer,
            admittedPeer: _ann,
            messages: messages,
            readWatermarksLoaded: true,
          )
        : roomBodyState(messages: messages),
    enableComposer: false,
    width: size.width,
    height: size.height,
    locale: locale,
    l10nOverride: l10nOverride,
    brightness: brightness,
    disableAnimations: disableAnimations,
  );
  await pumpUntilViewportDone(tester);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Finder _body(String id, String text) => find.descendant(
  of: messageBubble(id),
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is RichText &&
        widget.text.toPlainText(includePlaceholders: false) == text,
    description: 'rendered paragraph "$text"',
  ),
);

TextPainter _measureBody(WidgetTester tester, Finder body) {
  final paragraph = tester.widget<RichText>(body);
  return TextPainter(
    // Do not count the inline metadata placeholder as part of the message.
    text: TextSpan(
      text: paragraph.text.toPlainText(includePlaceholders: false),
      style: paragraph.text.style,
    ),
    textDirection: paragraph.textDirection,
    textScaler: paragraph.textScaler,
    locale: paragraph.locale,
  )..layout(maxWidth: tester.getSize(body).width);
}

Set<Color> _paintColors(WidgetTester tester, String id) {
  final paint = find.descendant(
    of: messageTile(id),
    matching: find.byWidgetPredicate(
      (widget) => widget is Material || widget is DecoratedBox,
    ),
  );
  return <Color>{
    for (final widget in tester.widgetList<Widget>(paint))
      ...switch (widget) {
        Material(:final color, :final shape) => [
          ?color,
          if (shape case RoomMessageBubbleShape(:final side))
            if (side.style != BorderStyle.none) side.color,
          if (shape case OutlinedBorder(:final side))
            if (side.style != BorderStyle.none) side.color,
        ],
        DecoratedBox(:final decoration) => switch (decoration) {
          ShapeDecoration(:final shape, :final color) => [
            ?color,
            if (shape case RoomMessageBubbleShape(:final side))
              if (side.style != BorderStyle.none) side.color,
            if (shape case OutlinedBorder(:final side))
              if (side.style != BorderStyle.none) side.color,
          ],
          BoxDecoration(:final color, :final border) => [
            ?color,
            if (border case Border(:final top))
              if (top.style != BorderStyle.none) top.color,
          ],
          _ => <Color>[],
        },
        _ => <Color>[],
      },
  }.where((color) => color.a > 0).toSet();
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'Incoming and outgoing bubbles use chat colors in ${brightness.name}',
      (
        tester,
      ) async {
        await _pumpChat(tester, [
          _message('peer'),
          _message('own', author: _viewer),
        ], brightness: brightness);
        final context = tester.element(messageBubble('peer'));
        final incoming = tester.widget<Material>(messageBubble('peer'));
        final outgoing = tester.widget<Material>(messageBubble('own'));
        final scheme = Theme.of(context).colorScheme;
        expect(
          (incoming.shape! as RoomMessageBubbleShape).side,
          BorderSide.none,
        );
        expect(incoming.color, context.tt.card);
        // primaryContainer and onPrimaryContainer are the theme's mappings
        // for brandContainer and onBrandContainer.
        expect(outgoing.color, scheme.primaryContainer);
        expect(
          tester.widget<RichText>(_body('own', 'Reply own')).text.style?.color,
          scheme.onPrimaryContainer,
        );
      },
    );
  }

  testWidgets(
    'RU phone: the 48 dp author avatar target leaves the 40 dp circle, the '
    'bubbles and their text where they were',
    (tester) async {
      await _pumpChat(
        tester,
        [
          _message('earlier'),
          _message('last', at: _noon.add(const Duration(minutes: 2))),
        ],
        size: const Size(375, 667),
        locale: const Locale('ru'),
      );
      final tt = tester.element(messageTile('last')).tt;
      final avatar = find.descendant(
        of: messageTile('last'),
        matching: find.byType(TenturaAvatar),
      );
      expect(
        find.descendant(
          of: messageTile('earlier'),
          matching: find.byType(TenturaAvatar),
        ),
        findsNothing,
      );
      final face = tester.getRect(
        find.descendant(of: avatar, matching: find.byType(ClipOval)),
      );
      final tileLeft = tester.getRect(messageTile('last')).left;
      expect(face.size, const Size.square(40));
      expect(face.left - tileLeft, tt.screenHPadding);

      final textInsets = <double>[];
      for (final id in ['earlier', 'last']) {
        final bubble = tester.getRect(messageBubble(id));
        expect(
          bubble.left - tester.getRect(messageTile(id)).left,
          tt.screenHPadding + tt.avatarGutter,
          reason: id,
        );
        textInsets.add(
          tester.getRect(_body(id, 'Reply $id')).left - bubble.left,
        );
      }
      expect(textInsets.first, textInsets.last);

      // The circle did not move, yet the target reaches past it.
      final avatarTarget = tester.renderObject(avatar);
      final hit = tester.hitTestOnBinding(
        face.center - const Offset(kMinInteractiveDimension / 2 - 1, 0),
      );
      expect(
        hit.path.map((entry) => entry.target),
        contains(avatarTarget),
        reason: 'a touch 1 dp inside the 48 dp box reaches the avatar',
      );
    },
  );

  testWidgets('Nearby messages group only across the same author and day', (
    tester,
  ) async {
    final beforeMidnight = DateTime(2026, 6, 9, 23, 59);
    await _pumpChat(tester, [
      _message('before-midnight', at: beforeMidnight),
      _message(
        'after-midnight',
        at: beforeMidnight.add(const Duration(minutes: 2)),
      ),
      _message(
        'different-author',
        author: _ben,
        at: DateTime(2026, 6, 10, 0, 2),
      ),
      _message('first', at: _noon),
      _message('grouped', at: _noon.add(const Duration(minutes: 2))),
      _message('five-minutes-later', at: _noon.add(const Duration(minutes: 7))),
    ]);
    Finder name(String id, String author) => find.descendant(
      of: messageBubble(id),
      matching: find.text(author),
    );
    expect(name('before-midnight', 'Ann'), findsOneWidget);
    expect(name('after-midnight', 'Ann'), findsOneWidget);
    expect(name('different-author', 'Ben'), findsOneWidget);
    expect(name('first', 'Ann'), findsOneWidget);
    expect(name('grouped', 'Ann'), findsNothing);
    expect(name('five-minutes-later', 'Ann'), findsOneWidget);
    final groupHeader = name('first', 'Ann');
    final senderContext = tester.element(groupHeader);
    final senderStyle = DefaultTextStyle.of(senderContext).style.merge(
      tester.widget<Text>(groupHeader).style,
    );
    final mutedMetadata = TenturaText.bodySmall(senderContext.tt.textMuted);
    expect(senderStyle.color, mutedMetadata.color);
    expect(senderStyle.fontWeight, mutedMetadata.fontWeight);
    expect(senderStyle.fontSize, mutedMetadata.fontSize);
    final days = find.byType(RoomDateSeparator);
    expect(days, findsNWidgets(2));
    expect(
      tester.getTopLeft(days.last).dy,
      greaterThanOrEqualTo(
        tester.getBottomLeft(messageBubble('before-midnight')).dy,
      ),
    );
    expect(
      tester.getBottomLeft(days.last).dy,
      lessThanOrEqualTo(tester.getTopLeft(messageBubble('after-midnight')).dy),
    );
    expect(
      tester.getTopLeft(messageBubble('grouped')).dy -
          tester.getBottomLeft(messageBubble('first')).dy,
      closeTo(2, 0.5),
    );
  });

  testWidgets('A short reply fits its time on one line without extra height', (
    tester,
  ) async {
    await _pumpChat(tester, [_message('own', author: _viewer, body: 'OK')]);
    final body = _body('own', 'OK');
    final painter = _measureBody(tester, body);
    addTearDown(painter.dispose);
    expect(painter.computeLineMetrics(), hasLength(1));
    expect(
      tester.getSize(messageBubble('own')).height,
      closeTo(painter.height + 24, 0.5),
    );
    expect(
      tester.getTopLeft(find.text('12:00')).dy,
      lessThan(tester.getBottomLeft(body).dy),
    );
  });

  testWidgets('A short grouped incoming reply reserves no extra line', (
    tester,
  ) async {
    await _pumpChat(tester, [
      _message('previous', body: 'I can help'),
      _message(
        'peer',
        body: 'OK',
        at: _noon.add(const Duration(minutes: 2)),
      ),
    ]);
    final bubble = messageBubble('peer');
    final body = _body('peer', 'OK');
    final painter = _measureBody(tester, body);
    addTearDown(painter.dispose);
    expect(painter.computeLineMetrics(), hasLength(1));
    expect(tester.getSize(bubble).height, closeTo(painter.height + 24, 0.5));
    final time = find.descendant(of: bubble, matching: find.text('12:02'));
    expect(tester.getTopLeft(time).dy, lessThan(tester.getBottomLeft(body).dy));
  });

  testWidgets(
    'A full last line gives time and ticks one compact trailing row',
    (
      tester,
    ) async {
      // An unbroken run fills the line rather than wrapping at a word break
      // and accidentally leaving enough space for the receipt strip.
      final probe = List.filled(96, 'W').join();
      await _pumpChat(tester, [
        _message('own', author: _viewer, body: probe),
      ], receipts: true);
      final probePainter = _measureBody(tester, _body('own', probe));
      final firstLine = probePainter.computeLineMetrics().first;
      final from = probePainter.getPositionForOffset(
        Offset(0, firstLine.baseline - 1),
      );
      final to = probePainter.getPositionForOffset(
        Offset(firstLine.width - 0.1, firstLine.baseline - 1),
      );
      final longBody = probe.substring(from.offset, to.offset);
      probePainter.dispose();
      expect(longBody.length, greaterThan(1));
      await _pumpChat(tester, [
        _message('own', author: _viewer, body: longBody),
      ], receipts: true);
      final paragraph = _body('own', longBody);
      final bubble = tester.getRect(messageBubble('own'));
      final time = tester.getRect(find.text('12:00'));
      final tick = tester.getRect(
        find.descendant(
          of: messageBubble('own'),
          matching: find.byType(RoomMessageReceiptGlyph),
        ),
      );
      final painter = _measureBody(tester, paragraph);
      addTearDown(painter.dispose);
      final textBottom = tester.getTopLeft(paragraph).dy + painter.height;
      final meta = time.expandToInclude(tick);
      expect(
        bubble.width - 24 - painter.computeLineMetrics().last.width,
        lessThan(meta.width),
        reason: 'the fixture must force a fallback',
      );
      expect(meta.top, greaterThanOrEqualTo(textBottom - 0.5));
      expect(meta.right, closeTo(bubble.right - 12, 0.5));
      expect(time.top, lessThan(tick.bottom));
      expect(tick.top, lessThan(time.bottom));
      expect(bubble.height, closeTo(painter.height + meta.height + 24, 0.5));
    },
  );

  testWidgets('Long text stays within the phone and desktop bubble caps', (
    tester,
  ) async {
    final message = _message(
      'long',
      author: _viewer,
      body: List.filled(28, 'Bring the ladder').join(' '),
    );
    await _pumpChat(tester, [message]);
    expect(
      tester.getSize(messageBubble('long')).width,
      lessThanOrEqualTo(tester.getSize(find.byType(ListView)).width * 0.85),
    );
    await _pumpChat(tester, [message], size: const Size(1440, 900));
    expect(tester.getSize(messageBubble('long')).width, lessThanOrEqualTo(480));
  });

  // One cap for every kind: a wide pane gives margins, not wider cards.
  for (final (kind, message) in [
    (
      'a poll',
      _message('m', body: 'Which day works?').copyWith(
        linkedPollingId: 'poll-1',
        pollDataJson: jsonEncode({
          'id': 'poll-1',
          'question': 'Which day works for all of us this month?',
          'pollType': 'single',
          'isAnonymous': true,
          'allowRevote': true,
          'myVariantIds': <String>[],
          'totalVotes': 1,
          'variants': [
            {'id': 'v1', 'description': 'Sunday', 'votesCount': 1},
            {'id': 'v2', 'description': 'Saturday', 'votesCount': 0},
          ],
        }),
      ),
    ),
    (
      'photos',
      _message('m', body: 'The garden').copyWith(
        attachments: [
          for (var i = 0; i < 3; i++)
            RoomMessageAttachment(
              id: 'photo-$i',
              kind: BeaconRoomMessageAttachmentKind.image,
              position: i,
              mime: 'image/jpeg',
              sizeBytes: 1,
              imageId: 'img-$i',
              imageAuthorId: _ann.id,
            ),
        ],
      ),
    ),
  ]) {
    testWidgets('$kind stops at the bubble cap on desktop', (tester) async {
      await _pumpChat(tester, [message], size: const Size(1440, 900));
      expect(
        tester.getSize(messageBubble('m')).width,
        lessThanOrEqualTo(TenturaSpacing.chatBubbleMaxWidth),
      );
    });
  }

  final longText = List.filled(28, 'Bring the ladder').join(' ');

  /// Own and others' messages; `peer` and `own` are each last in their group.
  List<RoomMessage> conversation() => [
    _message('other', author: _ben),
    _message('peer', body: longText),
    _message('own', author: _viewer, body: longText),
    _message('short', author: _viewer, body: 'OK'),
  ];

  const phone = Size(375, 667);
  const desktop = Size(1440, 900);

  for (final size in [phone, desktop]) {
    testWidgets(
      'No overflow button stands beside any bubble at '
      '${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        await _pumpChat(
          tester,
          conversation(),
          size: size,
          locale: const Locale('ru'),
        );
        for (final id in ['other', 'peer', 'own', 'short']) {
          // The chat is taller than a phone screen.
          await tester.dragUntilVisible(
            messageTile(id),
            find.byType(ListView),
            const Offset(0, -100),
          );
          await tester.pumpAndSettle();
          expect(messageBubble(id), findsOneWidget, reason: id);
          expect(
            find.descendant(
              of: messageTile(id),
              matching: find.byIcon(Icons.more_vert),
            ),
            findsNothing,
            reason: 'no overflow button beside message $id',
          );
          expect(
            find.descendant(
              of: messageTile(id),
              matching: find.byType(PersonMenuButton),
            ),
            findsNothing,
            reason: 'no author menu button beside message $id',
          );
        }
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.macOS,
      }),
    );
  }

  testWidgets(
    'On a phone long bubbles take 85% of the whole row, own and others alike',
    (tester) async {
      await _pumpChat(
        tester,
        conversation(),
        size: phone,
        locale: const Locale('ru'),
      );
      final tt = tester.element(messageTile('own')).tt;
      expect(
        tester.getSize(messageBubble('own')).width,
        closeTo(
          0.85 * (phone.width - tt.bubbleFarGutter - tt.screenHPadding),
          1,
        ),
        reason: 'own message',
      );
      expect(
        tester.getSize(messageBubble('peer')).width,
        closeTo(
          0.85 * (phone.width - 2 * tt.screenHPadding - tt.avatarGutter),
          1,
        ),
        reason: "another person's last message in a group",
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'On desktop own bubbles reach the right content edge and stay capped',
    (tester) async {
      await _pumpChat(tester, conversation(), size: desktop);
      for (final id in ['own', 'short']) {
        final tt = tester.element(messageTile(id)).tt;
        expect(
          tester.getRect(messageBubble(id)).right,
          closeTo(
            tester.getRect(messageTile(id)).right - tt.screenHPadding,
            1,
          ),
          reason: id,
        );
      }
      expect(
        tester.getSize(messageBubble('own')).width,
        lessThanOrEqualTo(480),
      );
      expect(
        tester.getSize(messageBubble('peer')).width,
        lessThanOrEqualTo(480),
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'On a phone a long press on the message text opens its actions, with no '
    'button beside the bubble',
    (tester) async {
      const ru = Locale('ru');
      await _pumpChat(tester, [_message('peer')], size: phone, locale: ru);
      expect(
        find.descendant(
          of: messageTile('peer'),
          matching: find.byIcon(Icons.more_vert),
        ),
        findsNothing,
      );
      await tester.longPress(_body('peer', 'Reply peer'));
      await tester.pumpAndSettle();
      expect(find.byType(TenturaSheetHeader), findsOneWidget);
      expect(
        find.text(lookupL10n(ru).beaconRoomMessageActionsTitle),
        findsOneWidget,
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'Tab focuses the reply without adding a button, Enter opens its actions '
    'and the next Tab leaves it',
    (tester) async {
      await _pumpChat(tester, [
        _message('other', author: _ben),
        _message('peer'),
      ], size: const Size(900, 720));
      bool replyHasKeyboardFocus() {
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused == null) return false;
        final focusTarget = find.byElementPredicate(
          (element) => identical(element, focused),
        );
        return find
                .descendant(
                  of: messageTile('peer'),
                  matching: focusTarget,
                  matchRoot: true,
                )
                .evaluate()
                .isNotEmpty &&
            find
                .ancestor(of: messageBubble('peer'), matching: focusTarget)
                .evaluate()
                .isNotEmpty;
      }

      expect(replyHasKeyboardFocus(), isFalse);
      for (var step = 0; step < 40 && !replyHasKeyboardFocus(); step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(
        replyHasKeyboardFocus(),
        isTrue,
        reason: 'Tab must reach this reply',
      );
      expect(
        find.descendant(
          of: messageTile('peer'),
          matching: find.byIcon(Icons.more_vert),
        ),
        findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(TenturaSheetHeader), findsOneWidget);
      expect(
        find.text(lookupL10n(const Locale('en')).beaconRoomMessageActionsTitle),
        findsOneWidget,
      );
      Navigator.of(tester.element(find.byType(TenturaSheetHeader))).pop();
      await tester.pumpAndSettle();
      for (var step = 0; step < 40 && !replyHasKeyboardFocus(); step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(replyHasKeyboardFocus(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(
        replyHasKeyboardFocus(),
        isFalse,
        reason: 'the message is a single tab stop',
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  for (final language in ['en', 'ru']) {
    testWidgets(
      'Every message has a labelled $language actions entry in semantics '
      'without hover, and activating it opens the actions',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          await _pumpChat(tester, [
            _message('peer'),
            _message('own', author: _viewer),
          ], locale: Locale(language));
          final l10n = L10n.of(tester.element(messageTile('peer')))!;
          expect(l10n.localeName, language);
          expect(find.byIcon(Icons.more_vert), findsNothing);
          for (final (id, author) in [('peer', _ann), ('own', _viewer)]) {
            final actions = messageActionsSemantics(
              roomMessageActionsCopy(l10n, author.displayName),
            );
            expect(actions, findsOne, reason: id);
            expect(
              find.semantics.byPredicate(
                (node) => node.label.contains('Reply $id'),
              ),
              findsAtLeast(1),
              reason: 'the text of message $id is still read out',
            );
            tester.semantics.tap(actions);
            await tester.pumpAndSettle();
            expect(find.byType(TenturaSheetHeader), findsOneWidget);
            expect(
              find.text(l10n.beaconRoomMessageActionsTitle),
              findsOneWidget,
            );
            Navigator.of(
              tester.element(find.byType(TenturaSheetHeader)),
            ).pop();
            await tester.pumpAndSettle();
          }
        } finally {
          semantics.dispose();
        }
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.macOS,
      }),
    );

    testWidgets(
      'The actions entry uses the active $language localization',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          await _pumpChat(
            tester,
            [_message('peer')],
            locale: Locale(language),
            l10nOverride: const _ActionCopyProbeDelegate(),
          );
          // Unlike a literal comparison against today's translations, this
          // catches the widget inlining either locale's current copy.
          final context = tester.element(messageTile('peer'));
          expect(L10n.of(context), isA<_ActionCopyProbe>());
          expect(find.byIcon(Icons.more_vert), findsNothing);
          expect(
            messageActionsSemantics(_probeLabel(_ann.displayName)),
            findsOne,
          );
        } finally {
          semantics.dispose();
        }
      },
      variant: const TargetPlatformVariant({TargetPlatform.macOS}),
    );
  }

  for (final reduceMotion in [false, true]) {
    testWidgets(
      'Jump selection clears in 1.2 seconds with ${reduceMotion ? 'reduced' : 'standard'} motion',
      (
        tester,
      ) async {
        await _pumpChat(tester, [
          _message('target'),
          _message('other'),
        ], disableAnimations: reduceMotion);
        final initial = _paintColors(tester, 'target');
        final untouched = _paintColors(tester, 'other');
        final chat = tester.state<BasicChatBodyState>(
          find.byType(BasicChatBody),
        );
        expect(
          await pumpWhileScrolling(tester, chat.scrollToMessage('target')),
          isTrue,
        );
        await tester.pump();
        final firstFrame = _paintColors(tester, 'target');
        await tester.pump(const Duration(milliseconds: 200));
        final active = _paintColors(tester, 'target');
        expect(_paintColors(tester, 'other'), untouched);
        final frames = <Set<Color>>[];
        for (var frame = 0; frame < 20; frame++) {
          await tester.pump(const Duration(milliseconds: 50));
          frames.add(_paintColors(tester, 'target'));
        }
        await tester.pump();
        expect(
          _paintColors(tester, 'target'),
          initial,
          reason: 'no residual fill or outline after the highlight interval',
        );
        final context = tester.element(messageBubble('target'));
        final scheme = Theme.of(context).colorScheme;
        Set<Color> opaque(Set<Color> colors) =>
            colors.map((color) => color.withValues(alpha: 1)).toSet();
        final newColors = opaque(active.difference(initial));
        expect(newColors, isNotEmpty);
        expect(
          newColors,
          everyElement(isIn([scheme.primary, scheme.secondaryContainer])),
        );
        expect(opaque(active), isNot(contains(context.tt.attentionHighlight)));
        expect(opaque(active), isNot(contains(scheme.tertiary)));
        bool isIntermediate(Set<Color> frame) =>
            !setEquals(frame, initial) && !setEquals(frame, active);
        if (reduceMotion) {
          expect(frames.any(isIntermediate), isFalse);
          expect(
            firstFrame,
            active,
            reason:
                'the reduced-motion highlight is immediate and does not fade',
          );
        }
      },
    );
  }
}

String _probeLabel(String name) => 'Probe: message actions for $name';

mixin _ActionCopyProbe on L10n {
  @override
  String roomMessageActionsFor(Object name) => _probeLabel('$name');
}

class _EnglishActionCopyProbe extends L10nEn with _ActionCopyProbe {}

class _RussianActionCopyProbe extends L10nRu with _ActionCopyProbe {}

class _ActionCopyProbeDelegate extends LocalizationsDelegate<L10n> {
  const _ActionCopyProbeDelegate();

  @override
  bool isSupported(Locale locale) => L10n.delegate.isSupported(locale);

  @override
  Future<L10n> load(Locale locale) => SynchronousFuture<L10n>(
    locale.languageCode == 'ru'
        ? _RussianActionCopyProbe()
        : _EnglishActionCopyProbe(),
  );

  @override
  bool shouldReload(_ActionCopyProbeDelegate old) => false;
}
