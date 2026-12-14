import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart' show SynchronousFuture, setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/components/room_message_bubble_shape.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_date_separator.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_receipt_glyph.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';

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
    final mutedLabel = TenturaText.labelMedium(senderContext.tt.textMuted);
    expect(senderStyle.color, mutedLabel.color);
    expect(senderStyle.fontWeight, mutedLabel.fontWeight);
    expect(senderStyle.fontSize, mutedLabel.fontSize);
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

  testWidgets(
    'Touch shows a labeled, full-size actions target at the bubble edge',
    (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        await _pumpChat(tester, [_message('peer')]);
        final l10n = L10n.of(tester.element(messageTile('peer')))!;
        final label = roomMessageActionsCopy(l10n, _ann.displayName);
        final actions = find.bySemanticsLabel(label).hitTestable();
        expect(actions, findsOneWidget);
        final button = tester.getRect(actions);
        final bubble = tester.getRect(messageBubble('peer'));
        final context = tester.element(actions);
        final distance = Directionality.of(context) == TextDirection.ltr
            ? button.left - bubble.right
            : bubble.left - button.right;
        expect(distance.abs(), lessThanOrEqualTo(8));
        final targetSize = tester.getSize(actions);
        expect(targetSize.width, greaterThanOrEqualTo(48));
        expect(targetSize.height, greaterThanOrEqualTo(48));
        final visual = find.descendant(
          of: actions,
          matching: find.byIcon(Icons.more_vert),
          matchRoot: true,
        );
        final icon = tester.widget<Icon>(visual);
        final iconTheme = IconTheme.of(tester.element(visual));
        expect(icon.size ?? iconTheme.size, 18);
        expect(icon.color ?? iconTheme.color, context.tt.icon);
      } finally {
        semantics.dispose();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  Finder desktopActions() => find
      .descendant(
        of: messageTile('peer'),
        matching: find.byIcon(Icons.more_vert),
      )
      .hitTestable();

  testWidgets(
    'Desktop actions appear only while the mouse hovers the reply',
    (tester) async {
      await _pumpChat(tester, [_message('peer')], size: const Size(900, 720));
      final actions = desktopActions();
      expect(actions, findsNothing);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(895, 5));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(messageBubble('peer')));
      await tester.pumpAndSettle();
      expect(actions, findsOneWidget);
      await mouse.moveTo(const Offset(895, 5));
      await tester.pumpAndSettle();
      expect(actions, findsNothing);
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'Tab focuses the reply and reveals its actions, which Enter opens',
    (tester) async {
      await _pumpChat(tester, [
        _message('other', author: _ben),
        _message('peer'),
      ], size: const Size(900, 720));
      final tile = messageTile('peer');
      final actions = desktopActions();
      bool replyHasKeyboardFocus() {
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused == null) return false;
        final focusTarget = find.byElementPredicate(
          (element) => identical(element, focused),
        );
        final focusIsInsideReply = find
            .descendant(of: tile, matching: focusTarget, matchRoot: true)
            .evaluate()
            .isNotEmpty;
        if (focusIsInsideReply) {
          return find
              .ancestor(
                of: messageBubble('peer'),
                matching: focusTarget,
              )
              .evaluate()
              .isNotEmpty;
        }
        // A row can also place its focus target just outside the tile. It
        // must own only this tile, not the entire scrollable or chat pane.
        final focusedTiles = find
            .descendant(
              of: focusTarget,
              matching: find.byType(RoomMessageTile),
            )
            .evaluate();
        return focusedTiles.length == 1 &&
            identical(focusedTiles.single, tester.element(tile));
      }

      expect(replyHasKeyboardFocus(), isFalse);
      expect(actions, findsNothing);
      for (var step = 0; step < 40 && !replyHasKeyboardFocus(); step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(
        replyHasKeyboardFocus(),
        isTrue,
        reason: 'Tab must reach this reply',
      );
      expect(actions, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(TenturaSheetHeader), findsOneWidget);
      expect(
        find.text(lookupL10n(const Locale('en')).beaconRoomMessageActionsTitle),
        findsOneWidget,
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets('Russian actions announce the generated label with the author', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      const ru = Locale('ru');
      await _pumpChat(tester, [_message('peer')], locale: ru);
      final l10n = L10n.of(tester.element(messageTile('peer')))!;
      final label = roomMessageActionsCopy(l10n, _ann.displayName);
      final english = roomMessageActionsCopy(
        lookupL10n(const Locale('en')),
        _ann.displayName,
      );
      expect(l10n.localeName, 'ru');
      expect(label, contains(_ann.displayName));
      expect(label, isNot(english));
      final actions = find.bySemanticsLabel(label).hitTestable();
      expect(actions, findsOneWidget);
      await tester.tap(actions);
      await tester.pumpAndSettle();
      expect(find.text(l10n.beaconRoomMessageActionsTitle), findsOneWidget);
    } finally {
      semantics.dispose();
    }
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  for (final language in ['en', 'ru']) {
    testWidgets(
      'Touch action semantics use the active $language localization',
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
          expect(
            find.bySemanticsLabel(_probeLabel(_ann.displayName)).hitTestable(),
            findsOneWidget,
          );
        } finally {
          semantics.dispose();
        }
      },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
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
