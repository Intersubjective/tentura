// The poll footer (vote count and «Изменить ответ») inside an own-message
// bubble on narrow phones: neither text may break inside a word.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_poll_card.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../support/typography_expectations.dart';
import 'support/room_body_harness.dart';

const _viewer = Profile(id: 'me', displayName: 'Я');
// A named voter with no avatar image: the footer must still link to them.
const _alice = Profile(id: 'u-alice', displayName: 'Алиса');
const _change = 'Изменить ответ';

enum _Kind { named, anonymous, withoutVoterIds, closed }

RoomPollData _poll(_Kind kind, int total) => RoomPollData(
  id: 'poll-1',
  question: 'Когда встречаемся?',
  pollType: PollType.range,
  isAnonymous: kind == _Kind.anonymous,
  myVariantIds: const ['a'],
  totalVotes: total,
  variants: [
    RoomPollVariant(
      id: 'a',
      description: 'Суббота',
      votesCount: total,
      avgScore: 4,
      voterIds: kind == _Kind.named || kind == _Kind.closed
          ? const ['u-alice']
          : null,
    ),
  ],
);

Future<void> _pumpRoom(
  WidgetTester tester, {
  required _Kind kind,
  required int total,
  required double width,
  required double scale,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await pumpBeaconRoomBody(
    tester,
    viewer: _viewer,
    width: width,
    height: 667,
    locale: const Locale('ru'),
    textScaler: TextScaler.linear(scale),
    enableComposer: false,
    roomState:
        roomBodyState(
          beaconStatus: kind == _Kind.closed
              ? BeaconStatus.closed
              : BeaconStatus.open,
          messages: [
            RoomMessage(
              id: 'm-poll',
              beaconId: 'b1',
              authorId: _viewer.id,
              author: _viewer,
              body: '',
              createdAt: DateTime.utc(2026),
              linkedPollingId: 'poll-1',
              pollDataJson: _poll(kind, total).encode(),
            ),
          ],
        ).copyWith(
          participants: [
            roomBodyAdmittedParticipant(beaconId: 'b1', profile: _viewer),
            roomBodyAdmittedParticipant(beaconId: 'b1', profile: _alice),
          ],
          participantsLoaded: true,
        ),
  );
  await tester.pumpAndSettle();
}

/// No word of [text] is split over two lines or cut off.
void _expectWholeWords(WidgetTester tester, String text, String reason) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: find.text(text), matching: find.byType(RichText)),
  );
  expect(paragraph.didExceedMaxLines, isFalse, reason: reason);
  for (final word in RegExp(r'\S+').allMatches(text)) {
    final lines = paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: word.start, extentOffset: word.end),
        )
        .map((box) => box.top.round())
        .toSet();
    expect(lines, hasLength(1), reason: '$reason: «${word[0]}» in «$text»');
  }
}

int _lineCount(WidgetTester tester, String text) => tester
    .renderObject<RenderParagraph>(
      find.descendant(of: find.text(text), matching: find.byType(RichText)),
    )
    .getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: text.length),
    )
    .map((box) => box.top.round())
    .toSet()
    .length;

void main() {
  setUpAll(loadBundledBodyFont);

  final l10n = L10nRu();

  for (final width in [320.0, 375.0]) {
    for (final scale in [1.0, 1.3]) {
      for (final kind in _Kind.values) {
        for (final total in [1, 23, 12345]) {
          testWidgets(
            '${kind.name} poll footer for $total votes keeps its words whole '
            'at $width px, scale $scale',
            (tester) async {
              await _pumpRoom(
                tester,
                kind: kind,
                total: total,
                width: width,
                scale: scale,
              );
              final closed = kind == _Kind.closed;
              final count = closed
                  ? l10n.beaconRoomPollClosedVotesCount(total)
                  : l10n.beaconRoomPollVotesCount(total);
              final reason = '${kind.name} $total at $width x$scale';
              expect(tester.takeException(), isNull, reason: reason);
              expect(find.text(count), findsOneWidget, reason: reason);
              _expectWholeWords(tester, count, reason);
              // The longer closed wording may take two lines.
              if (total < 100 && !closed) {
                expect(_lineCount(tester, count), 1, reason: reason);
              }
              final countRect = tester.getRect(find.text(count));
              expect(
                countRect.top,
                greaterThan(tester.getRect(find.text('Суббота')).bottom),
                reason: '$reason: the total stands under the list',
              );
              final card = tester.getRect(find.byType(RoomPollCard));
              expect(countRect.right, lessThanOrEqualTo(card.right));

              final link = find.ancestor(
                of: find.text(count),
                matching: find.byType(TextButton),
              );
              final hasVoters = kind == _Kind.named || kind == _Kind.closed;
              expect(link, hasVoters ? findsOneWidget : findsNothing);

              if (kind == _Kind.closed) {
                expect(find.text(_change), findsNothing, reason: reason);
              } else {
                _expectWholeWords(tester, _change, reason);
                final action = find.widgetWithText(TextButton, _change);
                final button = tester.getRect(action);
                final countControl = hasVoters ? link : find.text(count);
                final countWidth = tester
                    .renderObject<RenderBox>(countControl)
                    .getMaxIntrinsicWidth(double.infinity);
                final actionWidth = tester
                    .renderObject<RenderBox>(action)
                    .getMaxIntrinsicWidth(double.infinity);
                if (countWidth + actionWidth > card.width) {
                  expect(
                    button.top,
                    greaterThanOrEqualTo(countRect.bottom),
                    reason: '$reason: no room for both controls on one line',
                  );
                }
                expect(button.overlaps(countRect), isFalse, reason: reason);
                expect(button.right, lessThanOrEqualTo(card.right));
              }
            },
          );
        }
      }

      for (final total in [1, 12345]) {
        testWidgets(
          'voter list and Change answer stay tappable with $total votes '
          'at $width px, scale $scale',
          (tester) async {
            await _pumpRoom(
              tester,
              kind: _Kind.named,
              total: total,
              width: width,
              scale: scale,
            );
            final countLabel = l10n.beaconRoomPollVotesCount(total);
            final count = find.text(countLabel);
            expect(tester.takeException(), isNull);
            _expectWholeWords(tester, countLabel, 'count');
            await tester.ensureVisible(count);
            await tester.pumpAndSettle();
            await tester.tap(count);
            // The bubble's double-tap window holds the tap; nothing animates
            // meanwhile, so pumpAndSettle alone would stop before it ends.
            await tester.pump(kDoubleTapTimeout);
            await tester.pumpAndSettle();
            expect(find.widgetWithText(ListTile, 'Алиса'), findsOneWidget);
            Navigator.of(tester.element(find.byType(ListTile))).pop();
            await tester.pumpAndSettle();

            await tester.ensureVisible(find.text(_change));
            await tester.pumpAndSettle();
            await tester.tap(find.text(_change));
            await tester.pump(kDoubleTapTimeout);
            await tester.pumpAndSettle();
            expect(find.text(l10n.beaconRoomPollSubmitRatings), findsOneWidget);
          },
        );
      }
    }
  }
}
