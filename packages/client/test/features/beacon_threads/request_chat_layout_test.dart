import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/consts.dart' show kBeaconViewTabThreads;
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_unread_divider.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import '../beacon_view/beacon_view_screen_harness.dart';
import '../beacon_view/request_tabs_scroll_scenario.dart' show seedRequestRoom;
import 'support/compact_composer.dart';
import 'support/room_body_harness.dart' show roomBodyAdmittedParticipant;
import 'support/room_hint_wire_harness.dart';

const _phone = (size: kPhoneSurface, locale: Locale('ru'));
const _desktop = (size: Size(1440, 900), locale: Locale('en'));
const _scale = TextScaler.linear(1.3);
const _peer = 'Upeer0000001';
const _helper = 'Uhelper00001';

DateTime _todayAt(int minute) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day, 12, minute);
}

Map<String, dynamic> _row(
  String id, {
  String author = _peer,
  String name = 'Анна',
  String body = '',
  int minute = 0,
}) => roomHintWireMessageRow(
  id: id,
  authorId: author,
  authorTitle: name,
  createdAt: _todayAt(minute).toUtc().toIso8601String(),
  body: body,
);

Finder _tile(String id) => find.byWidgetPredicate(
  (widget) => widget is RoomMessageTile && widget.message.id == id,
);

Finder _inside(Finder scope, Finder target) =>
    find.descendant(of: scope, matching: target);

Future<void> _openDiscussion(
  WidgetTester tester, {
  required List<Map<String, dynamic>> rows,
  required Size size,
  required Locale locale,
  required Brightness brightness,
  int unread = 0,
  DateTime? lastSeenAt,
  String? admittingAuthor,
  String? helperName,
}) async {
  if (size == kPhoneSurface) await useComposerPhone(tester);
  final server = RoomHintWireServer()..messageRows = rows;
  final wire = (await tester.runAsync(() => RoomHintWire.start(server)))!;
  addTearDown(() => tester.runAsync(wire.close));
  final repo = RoomOverRealHintWireRepository(wire.repository);
  addTearDown(repo.dispose);
  final room = await seedRequestRoom(tester, messageCount: 0, repository: repo);
  var state = beaconViewHarnessAuthorState(authorId: roomHintWireViewerId);
  if (admittingAuthor != null) {
    final base = beaconViewHarnessAuthorState(authorId: _peer);
    state = base.copyWith(
      beacon: base.beacon.copyWith(
        author: Profile(id: _peer, displayName: admittingAuthor),
      ),
      myProfile: state.myProfile,
      roomParticipants: [
        ...base.roomParticipants,
        roomBodyAdmittedParticipant(
          beaconId: base.beacon.id,
          profile: state.myProfile,
        ),
        if (helperName != null)
          roomBodyAdmittedParticipant(
            beaconId: base.beacon.id,
            profile: Profile(id: _helper, displayName: helperName),
          ),
      ],
    );
    repo.participants = state.roomParticipants;
  }
  await pumpBeaconViewHarness(
    tester,
    size: size,
    locale: locale,
    brightness: brightness,
    textScaler: _scale,
    beaconState: state.copyWith(
      beacon: state.beacon.copyWith(
        title: locale.languageCode == 'ru'
            ? 'Перевозка стеллажей'
            : 'Move shelves',
      ),
    ),
    threadsState: beaconViewHarnessThreadsState(
      authorId: roomHintWireViewerId,
      threads: [
        RequestThread(
          threadId: RequestThread.generalId,
          kind: RequestThreadKind.general,
          unreadCount: unread,
          lastSeenAt: lastSeenAt ?? _todayAt(59),
        ),
      ],
    ),
    viewTab: kBeaconViewTabThreads,
    host: room.host,
    roomRepo: repo,
  );
  await tester.pumpAndSettle();
  expect(server.queried, contains('RoomMessageList'));
  expect(roomInput.hitTestable(), findsOneWidget);
  final context = tester.element(roomInput);
  expect(MediaQuery.sizeOf(context), size);
  expect(MediaQuery.textScalerOf(context).scale(10), closeTo(13, 0.001));
  expect(Localizations.localeOf(context), locale);
  expect(Theme.of(context).brightness, brightness);
  expect(tester.takeException(), isNull);
}

RenderParagraph _text(WidgetTester tester, Finder finder) {
  expect(finder, findsOneWidget);
  return tester.renderObject<RenderParagraph>(finder);
}

void _expectReadableMetadata(WidgetTester tester, Finder finder, String role) {
  final paragraph = _text(tester, finder);
  expect(
    paragraph.text.style!.fontSize,
    greaterThanOrEqualTo(14),
    reason: role,
  );
  expect(paragraph.textScaler.scale(14), closeTo(18.2, 0.01), reason: role);
  expect(paragraph.didExceedMaxLines, isFalse, reason: role);
}

/// Looks for a painted card surface covering the actual copy, not a particular
/// wrapper widget. The same pill can back the admission text and its quote.
Rect _cardBehind(WidgetTester tester, Finder finder) {
  final paragraph = _text(tester, finder);
  final card = tester.element(finder).tt.card;
  final pattern = find.ancestor(
    of: finder,
    matching: find.byType(TenturaChatBackground),
  );
  expect(pattern, findsOneWidget);
  final patternLayer = tester.renderObject(pattern);
  final textRect = paragraph.localToGlobal(Offset.zero) & paragraph.size;
  var ancestor = paragraph.parent;
  while (ancestor != null && !identical(ancestor, patternLayer)) {
    final isCard = switch (ancestor) {
      RenderDecoratedBox(
        :final decoration,
        position: DecorationPosition.background,
      ) =>
        switch (decoration) {
          BoxDecoration(:final color, :final borderRadius, :final shape) =>
            color == card && (borderRadius != null || shape == BoxShape.circle),
          ShapeDecoration(:final color) => color == card,
          _ => false,
        },
      RenderPhysicalShape(:final color) => color == card,
      RenderPhysicalModel(:final color, :final borderRadius) =>
        color == card && borderRadius != null,
      _ => false,
    };
    if (isCard && ancestor is RenderBox) {
      final rect = ancestor.localToGlobal(Offset.zero) & ancestor.size;
      if (rect.left <= textRect.left &&
          rect.right >= textRect.right &&
          rect.top <= textRect.top &&
          rect.bottom >= textRect.bottom) {
        expect(paragraph.didExceedMaxLines, isFalse);
        return rect;
      }
    }
    ancestor = ancestor.parent;
  }
  fail('No card pill behind ${paragraph.text.toPlainText()}');
}

void _expectIconGroupedWithCopy(WidgetTester tester, Finder tile, Finder line) {
  final paragraph = _text(tester, line);
  final labels = paragraph
      .getBoxesForSelection(
        TextSelection(
          baseOffset: 0,
          extentOffset: paragraph.text.toPlainText().length,
        ),
      )
      .map((box) => box.toRect().shift(paragraph.localToGlobal(Offset.zero)))
      .toList();
  expect(
    labels,
    hasLength(greaterThanOrEqualTo(2)),
    reason: 'multi-line fixture',
  );
  expect(paragraph.textAlign, TextAlign.center);
  final copyBox = tester.getRect(line);
  final icon = _inside(tile, find.byType(Icon));
  if (icon.evaluate().isEmpty) {
    // Dropping the icon is fine, but it should not turn into a left-aligned
    // notice: both the paragraph and its text alignment must be centered.
    expect(copyBox.center.dx, closeTo(tester.getCenter(tile).dx, 1));
    return;
  }
  expect(icon, findsOneWidget);
  final glyph = tester.getRect(icon);
  final nearLine = labels.any(
    (label) =>
        (glyph.center.dy - label.center.dy).abs() <= label.height / 2 &&
        ((glyph.right <= label.left && label.left - glyph.right <= 16) ||
            (label.right <= glyph.left && glyph.left - label.right <= 16)),
  );
  // Selection boxes can include trailing wrap spaces even when the paragraph
  // is centered. Compare its alignment axis for a glyph on a separate line.
  final centered =
      (glyph.center.dx - copyBox.center.dx).abs() <= 1 &&
      (glyph.bottom <= copyBox.top || glyph.top >= copyBox.bottom);
  expect(
    nearLine || centered,
    isTrue,
    reason:
        'The admission icon $glyph should be centered with the copy '
        'or immediately beside a line of it, not at the gutter: $labels',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadBundledBodyFont);
  tearDown(unregisterBeaconViewHarnessGetIt);

  for (final (label, surface) in [
    ('RU phone', _phone),
    ('EN desktop', _desktop),
  ]) {
    final (:size, :locale) = surface;
    final l10n = lookupL10n(locale);
    final ru = locale.languageCode == 'ru';
    final name = ru ? 'Анна' : 'Clara';
    final longName = ru
        ? 'Преображенский-Вознесенский Дмитрий Александрович'
        : 'Clara Featherstonehaugh-Oswald Montgomery von Schwarzenberg';
    final draft = ru
        ? 'Первая строка\nВторая строка\nТретья строка'
        : 'First line\nSecond line\nThird line';
    for (final brightness in Brightness.values) {
      group('$label ${brightness.name} at large text', () {
        Future<void> open(
          WidgetTester tester,
          List<Map<String, dynamic>> rows,
        ) => _openDiscussion(
          tester,
          rows: rows,
          size: size,
          locale: locale,
          brightness: brightness,
        );

        testWidgets('emoji, attach and send stay aligned when a draft grows', (
          tester,
        ) async {
          await open(tester, []);
          final attach = find.byTooltip(l10n.beaconRoomAttachMenuTooltip);
          final controls = [attach, roomEmoji, roomSend];
          for (final text in [draft.split('\n').first, draft]) {
            await tester.enterText(roomInput, text);
            await tester.pump();
            for (final target in controls) {
              expect(target.hitTestable(), findsOneWidget);
            }
            final y = tester.getCenter(roomSend).dy;
            expect(tester.getCenter(attach).dy, closeTo(y, 1));
            expect(
              tester.getCenter(roomEmoji).dy,
              closeTo(y, 1),
              reason: 'Draft: $text',
            );
            expect(tester.takeException(), isNull);
          }
        });

        if (size == kPhoneSurface) {
          testWidgets('two reactions that fit the bubble share one row', (
            tester,
          ) async {
            await open(tester, [
              _row(
                  'reacted',
                  name: name,
                  body: 'Можно встретиться утром и вместе перевезти стеллажи',
                )
                ..['editedAt'] = _todayAt(1).toUtc().toIso8601String()
                ..['reactionsJson'] = jsonEncode({'❤️': 1, '👍': 1})
                ..['reactorsJson'] = jsonEncode({
                  '❤️': [
                    {'id': _helper, 'displayName': 'Ира'},
                  ],
                  '👍': [
                    {'id': roomHintWireViewerId, 'displayName': 'Клара'},
                  ],
                }),
            ]);
            for (final emoji in ['❤️', '👍']) {
              expect(
                _inside(_tile('reacted'), find.text(emoji)).hitTestable(),
                findsOneWidget,
              );
            }
            final rects = [
              for (final emoji in ['❤️', '👍'])
                tester.getRect(
                  find.byKey(ValueKey('reacted-re-$emoji')).hitTestable(),
                ),
            ];
            for (final rect in rects) {
              expect(rect.size.shortestSide, greaterThanOrEqualTo(48));
            }
            expect(
              _inside(
                _tile('reacted'),
                find.text(l10n.beaconRoomMessageEdited),
              ).hitTestable(),
              findsOneWidget,
            );
            expect(rects.first.overlaps(rects.last), isFalse);
            expect(rects.first.center.dy, closeTo(rects.last.center.dy, 1));
          });

          testWidgets(
            'opening at unread messages reveals the whole pill below the tabs',
            (tester) async {
              const firstUnread = 'Начало непрочитанных сообщений';
              await _openDiscussion(
                tester,
                size: size,
                locale: locale,
                brightness: brightness,
                unread: 10,
                lastSeenAt: _todayAt(3),
                rows: [
                  for (var i = 0; i < 14; i++)
                    _row(
                      'history-$i',
                      author: i.isEven ? _peer : _helper,
                      name: i.isEven ? 'Анна' : 'Ира',
                      minute: i,
                      body: i == 4
                          ? firstUnread
                          : 'Сообщение $i о том, как и когда мы сможем перевезти стеллажи.',
                    ),
                ],
              );
              final label = find.text(l10n.beaconRoomUnreadDividerCount(10));
              final divider = find.byType(RoomUnreadDivider);
              expect(_inside(divider, label), findsOneWidget);
              final band = _cardBehind(tester, label);
              final tabs = tester.getRect(find.byType(BeaconSurfaceTabs));
              final viewport = tester.getRect(roomViewport);
              final first = find.text(firstUnread, findRichText: true);
              expect(first, findsOneWidget);
              expect(
                band.top,
                greaterThanOrEqualTo(tabs.bottom),
                reason: 'The unread divider must not be hidden under the tabs',
              );
              expect(
                band.top,
                greaterThanOrEqualTo(viewport.top),
                reason: 'The list viewport must not crop the divider',
              );
              expect(band.bottom, lessThanOrEqualTo(viewport.bottom));
              expect(
                tester.getRect(first).top,
                greaterThanOrEqualTo(band.bottom),
              );
              expect(first.hitTestable(), findsOneWidget);
            },
          );
        }

        for (final (role, copy) in [
          ('timestamp', '12:00'),
          ('assistant attribution', l10n.beaconRoomMessageViaAssistant),
          ('edited timestamp', '12:02'),
          ('sender name', name),
          // The review explicitly includes the Today divider in its 14 px
          // floor. A card pill is its backing, not a 12 px type exception.
          ('Today date pill', l10n.beaconRoomDateToday),
        ]) {
          testWidgets('$role is readable at the metadata size', (tester) async {
            await open(tester, [
              _row('plain', name: name, body: ru ? 'Привет!' : 'Hello!'),
              _row(
                'assistant',
                author: roomHintWireViewerId,
                body: ru ? 'Я помогу' : 'I can help',
                minute: 1,
              )..['viaAgent'] = true,
              _row(
                'edited',
                name: name,
                body: ru ? 'До встречи!' : 'See you!',
                minute: 2,
              )..['editedAt'] = _todayAt(3).toUtc().toIso8601String(),
            ]);
            final matching = find.textContaining(copy, findRichText: true);
            final target = switch (role) {
              'timestamp' || 'sender name' => _inside(_tile('plain'), matching),
              'assistant attribution' => _inside(_tile('assistant'), matching),
              'edited timestamp' => _inside(_tile('edited'), matching),
              _ => matching,
            };
            _expectReadableMetadata(tester, target, role);
          });
        }

        for (final viewerJoined in [true, false]) {
          final offer = ru
              ? 'Есть машина, свободен с 10 до 12'
              : 'I have a car and am free from ten until noon';
          // Keep the notice multiline in the wider desktop chat pane too.
          final actor = ru
              ? 'Александр Константинопольский'
              : 'Alexander James Featherstonehaugh-Oswald Montgomery';
          final copy = viewerJoined
              ? l10n.beaconRoomViewerAdmittedByActor(actor)
              : l10n.beaconRoomParticipantJoinedByActor(name, actor);
          final quote = l10n.beaconRoomParticipantJoinedOfferQuote(offer);
          Future<void> openAdmission(WidgetTester tester) => _openDiscussion(
            tester,
            size: size,
            locale: locale,
            brightness: brightness,
            admittingAuthor: actor,
            helperName: viewerJoined ? null : name,
            rows: [
              _row(
                'member',
                author: _helper,
                name: name,
                body: ru ? 'Могу помочь' : 'I can help',
              ),
              _row('admission', name: actor, minute: 1)
                ..['semanticMarker'] =
                    BeaconRoomSemanticMarker.participantJoined
                ..['systemPayloadJson'] = jsonEncode({
                  'joinedUserId': viewerJoined ? roomHintWireViewerId : _helper,
                  'actorUserId': _peer,
                  'admissionReason': 'accept',
                  'offerNote': offer,
                }),
            ],
          );
          final scenario = viewerJoined
              ? 'viewer admission'
              : 'another helper’s admission';
          for (final (part, text) in [
            ('notice', copy),
            ('offer quote', quote),
          ]) {
            testWidgets('$scenario $part stands on a card above the pattern', (
              tester,
            ) async {
              await openAdmission(tester);
              _cardBehind(
                tester,
                _inside(_tile('admission'), find.text(text)),
              );
            });
          }
          testWidgets('$scenario icon stays with the multiline notice', (
            tester,
          ) async {
            await openAdmission(tester);
            final tile = _tile('admission');
            _expectIconGroupedWithCopy(
              tester,
              tile,
              _inside(tile, find.text(copy)),
            );
          });
        }

        for (final (part, text) in [
          ('title', l10n.beaconRoomEmptyTitle),
          ('explanation', l10n.beaconRoomEmptyBody),
        ]) {
          testWidgets(
            'empty Discussion $part stands on a card above the pattern',
            (tester) async {
              await open(tester, []);
              _cardBehind(tester, find.text(text));
            },
          );
        }

        testWidgets(
          'draft and sent message use the same body size and line pitch',
          (tester) async {
            await open(tester, [
              _row('sent', author: roomHintWireViewerId, body: draft),
            ]);
            await tester.enterText(roomInput, draft);
            await tester.pump();
            expect(inputField(tester).controller!.text, draft);
            final editor = tester
                .state<EditableTextState>(
                  _inside(roomInput, find.byType(EditableText)),
                )
                .renderEditable;
            final sent = _text(
              tester,
              _inside(_tile('sent'), find.text(draft, findRichText: true)),
            );
            final draftStyle = editor.text!.style!;
            final sentStyle = sent.text.style!;
            expect(sentStyle.fontSize, 16, reason: 'Message body role');
            expect(sentStyle.height! * sentStyle.fontSize!, closeTo(24, 0.01));
            expect(editor.textScaler.scale(16), closeTo(20.8, 0.01));
            expect(sent.textScaler.scale(16), closeTo(20.8, 0.01));
            expect(draftStyle.fontSize, sentStyle.fontSize);
            expect(draftStyle.height, sentStyle.height);
            expect(tester.takeException(), isNull);
          },
        );

        testWidgets(
          'long sender names use one line in the bubble and its reply quote',
          (tester) async {
            final source = ru ? 'Где встречаемся?' : 'Where are we meeting?';
            await open(tester, [
              _row('source', name: longName, body: source),
              _row(
                  'reply',
                  author: roomHintWireViewerId,
                  body: ru ? 'У входа' : 'At the entrance',
                  minute: 1,
                )
                ..['replyToMessageId'] = 'source'
                ..['replyToAuthorId'] = _peer
                ..['replyToAuthorTitle'] = longName
                ..['replyToBodyExcerpt'] = source,
            ]);
            expect(
              _inside(_tile('reply'), find.text(source, findRichText: true)),
              findsOneWidget,
            );
            for (final id in ['reply', 'source']) {
              final paragraph = _text(
                tester,
                _inside(_tile(id), find.text(longName, findRichText: true)),
              );
              final unwrapped = TextPainter(
                text: paragraph.text,
                textDirection: paragraph.textDirection,
                textScaler: paragraph.textScaler,
                locale: paragraph.locale,
                textHeightBehavior: paragraph.textHeightBehavior,
                strutStyle: paragraph.strutStyle,
              )..layout();
              try {
                expect(
                  paragraph.size.height,
                  lessThanOrEqualTo(unwrapped.height + 1),
                  reason: '$id name takes more than one line',
                );
                if (unwrapped.width > paragraph.size.width + 1) {
                  expect(
                    paragraph.overflow,
                    TextOverflow.ellipsis,
                    reason: '$id name',
                  );
                  expect(
                    paragraph.didExceedMaxLines,
                    isTrue,
                    reason: '$id name needs truncation',
                  );
                }
              } finally {
                unwrapped.dispose();
              }
            }
          },
        );
      });
    }
  }
}
