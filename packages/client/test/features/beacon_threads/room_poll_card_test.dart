// A range poll is rated on one bar of five segments per variant; after voting
// the same bar shows the average with the viewer's own score marked.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_poll_card.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/range_poll_wire_fixture.dart';
import '../../support/phone_surface.dart';
import 'support/poll_rating_bar.dart';

const _a = 'Вариант А';
const _b = 'Вариант Б';
const _c = 'Вариант В';
const _submit = 'Отправить оценки';
const _change = 'Изменить ответ';

typedef _Variant = ({
  String id,
  String name,
  int votes,
  double? avg,
  int? mine,
});

_Variant _v(
  String id,
  String name, {
  int votes = 0,
  double? avg,
  int? mine,
}) => (id: id, name: name, votes: votes, avg: avg, mine: mine);

/// A range poll as the server sends it.
RoomPollData _poll(
  List<_Variant> variants, {
  List<String> myVariantIds = const [],
  int totalVotes = 0,
}) => RoomPollData.tryParse(
  jsonEncode({
    'id': 'poll-1',
    'question': 'Насколько это полезно?',
    'pollType': 'range',
    'isAnonymous': true,
    'allowRevote': true,
    'myVariantIds': myVariantIds,
    'totalVotes': totalVotes,
    'variants': [
      for (final v in variants)
        {
          'id': v.id,
          'description': v.name,
          'votesCount': v.votes,
          'avgScore': v.avg,
          ...ownScoreFields(v.mine),
        },
    ],
  }),
)!;

/// Votes as "variant:score", one entry per `onVote` call.
List<String> _votes = [];

Future<void> _pump(
  WidgetTester tester,
  RoomPollData poll, {
  Locale locale = const Locale('ru'),
  double textScale = 1,
  bool closed = false,
}) async {
  await usePhoneSurface(tester);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    RepaintBoundary(
      key: ratingShotKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: TenturaTheme.light(),
        locale: locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: RoomPollCard(
              poll: poll,
              isClosed: closed,
              onVote: (ids, {score}) => _votes.add('${ids.single}:$score'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

RoomPollData get _unvoted => _poll([_v('a', _a), _v('b', _b)]);

Future<void> _rate(
  WidgetTester tester,
  String variant,
  int value, {
  String of = 'из',
}) async {
  final segment = ratingSegment(variant, value, of: of);
  expect(segment, findsOneWidget);
  await tester.tap(segment);
  await tester.pumpAndSettle();
}

bool _submitEnabled(WidgetTester tester, [String label = _submit]) =>
    tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, label))
        .onPressed !=
    null;

void _semanticsTest(
  String description,
  Future<void> Function(WidgetTester tester) body,
) => testWidgets(description, (tester) async {
  _votes = [];
  final semantics = tester.ensureSemantics();
  try {
    await body(tester);
  } finally {
    semantics.dispose();
  }
});

void main() {
  group('Rating bar layout on a phone', () {
    for (final scale in [1.0, 1.3]) {
      _semanticsTest(
        'five equal segments of at least 48 px sit on one line (scale $scale)',
        (tester) async {
          await _pump(tester, _unvoted, textScale: scale);

          expect(find.byType(ChoiceChip), findsNothing);
          expect(find.byType(Slider), findsNothing);
          for (final variant in [_a, _b]) {
            final rects = [
              for (var value = 1; value <= 5; value++)
                tester.getRect(ratingSegment(variant, value)),
            ];
            for (var i = 0; i < 5; i++) {
              expect(rects[i].top, moreOrLessEquals(rects[0].top, epsilon: 1));
              expect(
                rects[i].width,
                moreOrLessEquals(rects[0].width, epsilon: 1),
              );
              expect(rects[i].height, greaterThanOrEqualTo(48));
              if (i > 0) {
                expect(
                  rects[i].left,
                  greaterThanOrEqualTo(rects[i - 1].right - 1),
                );
              }
            }
            expect(rects.last.right, lessThanOrEqualTo(375));
            // The paint may be shorter than its hit region, but even a tap
            // just inside the top edge of each segment selects that segment.
            for (var index = 0; index < rects.length; index++) {
              await tester.tapAt(rects[index].topCenter + const Offset(0, 1));
              await tester.pumpAndSettle();
              expect(selectedRatings(tester, variant), [index + 1]);
            }
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final (locale, low, high, of) in [
      (const Locale('ru'), 'против', 'очень за', 'из'),
      (const Locale('en'), 'against', 'strongly for', 'of'),
    ]) {
      _semanticsTest(
        'the ends of each scale are captioned below it (${locale.languageCode})',
        (tester) async {
          await _pump(tester, _unvoted, locale: locale);

          expect(find.text(low), findsNWidgets(2));
          expect(find.text(high), findsNWidgets(2));
          for (final (index, variant) in [_a, _b].indexed) {
            final first = tester.getRect(ratingSegment(variant, 1, of: of));
            final last = tester.getRect(ratingSegment(variant, 5, of: of));
            final lowRect = tester.getRect(find.text(low).at(index));
            final highRect = tester.getRect(find.text(high).at(index));
            expect(lowRect.top, greaterThan(first.center.dy));
            expect(highRect.top, greaterThan(last.center.dy));
            expect(lowRect.left, moreOrLessEquals(first.left, epsilon: 8));
            expect(highRect.right, moreOrLessEquals(last.right, epsilon: 8));
            if (index == 0) {
              final nextTop = tester.getRect(find.text(_b)).top;
              expect(lowRect.bottom, lessThanOrEqualTo(nextTop));
              expect(highRect.bottom, lessThanOrEqualTo(nextTop));
            }
          }
        },
      );
    }
  });

  group('Choosing a score', () {
    _semanticsTest(
      'the row shows a dash, then the chosen number, and segments fill up to it',
      (tester) async {
        await _pump(tester, _unvoted);
        expect(variantRowEnd(tester, _a), '—');
        expect(selectedRatings(tester, _a), isEmpty);
        final rects = [
          for (var value = 1; value <= 5; value++)
            tester.getRect(ratingSegment(_a, value)),
        ];
        final empty = await RatingShot.take(tester);

        await _rate(tester, _a, 4);

        expect(variantRowEnd(tester, _a), '4');
        expect(variantRowEnd(tester, _b), '—');
        expect(selectedRatings(tester, _a), [4]);
        final filled = await RatingShot.take(tester);
        for (var i = 0; i < 5; i++) {
          final change = pixelDifference(
            empty.pixels(rects[i]),
            filled.pixels(rects[i]),
          );
          expect(
            change,
            i < 4 ? greaterThan(kVisiblyDifferent) : lessThan(kSameLook),
            reason: 'segment ${i + 1}',
          );
        }
        expect(_votes, isEmpty);
      },
    );

    _semanticsTest('tapping the chosen segment clears the score', (
      tester,
    ) async {
      await _pump(tester, _unvoted);
      await _rate(tester, _a, 4);
      await _rate(tester, _a, 4);

      expect(variantRowEnd(tester, _a), '—');
      expect(selectedRatings(tester, _a), isEmpty);
      expect(_votes, isEmpty);
    });

    _semanticsTest(
      'a horizontal drag sets the score the finger is on, within 1 to 5',
      (tester) async {
        await _pump(tester, _unvoted);
        Offset at(int value) => tester.getCenter(ratingSegment(_a, value));
        final y = at(1).dy;

        final gesture = await tester.startGesture(at(2));
        await gesture.moveTo(at(3));
        await tester.pump();
        expect(variantRowEnd(tester, _a), '3');
        await gesture.moveTo(at(5));
        await tester.pump();
        expect(variantRowEnd(tester, _a), '5');
        await gesture.moveTo(Offset(1, y));
        await tester.pump();
        expect(variantRowEnd(tester, _a), '1');
        await gesture.moveTo(Offset(374, y));
        await tester.pump();
        expect(variantRowEnd(tester, _a), '5');
        await gesture.up();
        await tester.pumpAndSettle();

        expect(selectedRatings(tester, _a), [5]);
        expect(variantRowEnd(tester, _b), '—');
        expect(_votes, isEmpty);
        await tester.tap(find.text(_submit));
        await tester.pump();
        expect(_votes, ['a:5']);
      },
    );

    _semanticsTest(
      'a drag that ends on the current value keeps it instead of clearing',
      (tester) async {
        await _pump(tester, _unvoted);
        Offset at(int value) => tester.getCenter(ratingSegment(_a, value));
        await _rate(tester, _a, 4);

        await tester.dragFrom(at(2), at(4) - at(2));
        await tester.pumpAndSettle();
        expect(selectedRatings(tester, _a), [4]);

        final gesture = await tester.startGesture(at(4));
        await gesture.moveTo(at(2));
        await tester.pump();
        await gesture.moveTo(at(4));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(selectedRatings(tester, _a), [4]);
        expect(variantRowEnd(tester, _a), '4');
      },
    );
  });

  group('Submitting a first vote', () {
    for (final (locale, submit, of) in [
      (const Locale('ru'), _submit, 'из'),
      (const Locale('en'), 'Submit ratings', 'of'),
    ]) {
      _semanticsTest(
        'Submit is enabled only while some score is set, and only it votes '
        '(${locale.languageCode})',
        (tester) async {
          await _pump(tester, _unvoted, locale: locale);
          expect(_submitEnabled(tester, submit), isFalse);

          await _rate(tester, _b, 2, of: of);
          expect(_submitEnabled(tester, submit), isTrue);
          await _rate(tester, _b, 2, of: of);
          expect(_submitEnabled(tester, submit), isFalse);
          await _rate(tester, _a, 4, of: of);
          expect(_submitEnabled(tester, submit), isTrue);
          expect(_votes, isEmpty);
          expect(variantRowEnd(tester, _b), '—');

          await tester.tap(find.text(submit));
          await tester.pump();
          expect(_votes, ['a:4'], reason: 'unset variants are not submitted');
        },
      );
    }
  });

  group('Changing an answer', () {
    final rated = _poll(
      [
        _v('a', _a, votes: 1, avg: 4, mine: 4),
        _v('b', _b, votes: 1, avg: 2, mine: 2),
        _v('c', _c),
      ],
      myVariantIds: ['a', 'b'],
      totalVotes: 1,
    );

    Future<void> open(WidgetTester tester) async {
      await _pump(tester, rated);
      await tester.tap(find.text(_change));
      await tester.pumpAndSettle();
    }

    Future<void> submit(WidgetTester tester) async {
      await tester.ensureVisible(find.text(_submit));
      await tester.tap(find.text(_submit));
      await tester.pumpAndSettle();
    }

    Future<void> rate(WidgetTester tester, String variant, int value) async {
      final segment = ratingSegment(variant, value);
      expect(segment, findsOneWidget);
      await tester.ensureVisible(segment);
      await _rate(tester, variant, value);
    }

    _semanticsTest('the own scores are prefilled and nothing is to submit', (
      tester,
    ) async {
      await open(tester);

      expect(variantRowEnd(tester, _a), '4');
      expect(variantRowEnd(tester, _b), '2');
      expect(variantRowEnd(tester, _c), '—');
      expect(selectedRatings(tester, _a), [4]);
      expect(selectedRatings(tester, _b), [2]);
      expect(selectedRatings(tester, _c), isEmpty);
      expect(_submitEnabled(tester), isFalse);
    });

    _semanticsTest('only changed variants are sent, a cleared one as 0', (
      tester,
    ) async {
      await open(tester);
      await rate(tester, _a, 5);
      await rate(tester, _b, 2);
      expect(variantRowEnd(tester, _b), '—');
      await submit(tester);

      expect(_votes, unorderedEquals(['a:5', 'b:0']));
    });

    _semanticsTest('clearing every score can be submitted', (tester) async {
      await open(tester);
      await rate(tester, _a, 4);
      await rate(tester, _b, 2);
      expect(_submitEnabled(tester), isTrue);
      await submit(tester);

      expect(_votes, unorderedEquals(['a:0', 'b:0']));
    });

    _semanticsTest('restoring the original scores disables Submit', (
      tester,
    ) async {
      await open(tester);
      await rate(tester, _a, 5);
      await rate(tester, _b, 2);
      expect(_submitEnabled(tester), isTrue);
      await rate(tester, _a, 4);
      await rate(tester, _b, 2);

      expect(_submitEnabled(tester), isFalse);
      expect(_votes, isEmpty);
    });
  });

  group('Results on the rating bar', () {
    RoomPollData voted(double? avg, {int? mine = 2}) => _poll(
      [_v('a', _a, votes: 2, avg: avg, mine: mine)],
      myVariantIds: ['a'],
      totalVotes: 2,
    );

    Future<(RatingShot, Rect)> shot(
      WidgetTester tester,
      RoomPollData poll, {
      String variantId = 'a',
    }) async {
      await _pump(tester, poll);
      final rect = tester.getRect(ratingBar(variantId));
      return (await RatingShot.take(tester), rect);
    }

    double difference(
      (RatingShot, Rect) x,
      (RatingShot, Rect) y,
      int value, {
      double from = 0.04,
      double to = 0.96,
    }) => pixelDifference(
      x.$1.pixels(barColumn(x.$2, value), from: from, to: to),
      y.$1.pixels(barColumn(y.$2, value), from: from, to: to),
    );

    testWidgets('an average of 3.5 fills three and a half segments', (
      tester,
    ) async {
      _votes = [];
      final three = await shot(tester, voted(3));
      final four = await shot(tester, voted(4));
      final half = await shot(tester, voted(3.5));

      expect(find.text('3.5/5'), findsOneWidget);
      expect(find.text('(2)'), findsOneWidget);
      for (final value in [1, 2, 3]) {
        expect(difference(half, four, value), lessThan(kSameLook));
      }
      expect(difference(half, three, 5), lessThan(kSameLook));
      expect(
        difference(half, four, 4, from: 0.1, to: 0.4),
        lessThan(kSameLook),
      );
      expect(
        difference(half, three, 4, from: 0.1, to: 0.4),
        greaterThan(kVisiblyDifferent),
      );
      expect(
        difference(half, three, 4, from: 0.6, to: 0.9),
        lessThan(kSameLook),
      );
      expect(
        difference(half, four, 4, from: 0.6, to: 0.9),
        greaterThan(kVisiblyDifferent),
      );
    });

    testWidgets('the own score is marked on its segment, apart from the fill', (
      tester,
    ) async {
      _votes = [];
      final two = await shot(tester, voted(3));
      final five = await shot(tester, voted(3, mine: 5));

      for (final value in [2, 5]) {
        expect(
          difference(two, five, value),
          greaterThan(kVisiblyDifferent),
          reason: 'segment $value',
        );
      }
      for (final value in [1, 3, 4]) {
        expect(
          difference(two, five, value),
          lessThan(kSameLook),
          reason: 'segment $value',
        );
      }
    });

    testWidgets('a variant the viewer did not rate carries no own mark', (
      tester,
    ) async {
      _votes = [];
      Future<(RatingShot, Rect)> withOwnMark(int? mine) => shot(
        tester,
        _poll(
          [
            _v('a', _a, votes: 1, avg: 3, mine: 3),
            _v('b', _b, votes: 3, avg: 3, mine: mine),
          ],
          myVariantIds: ['a', if (mine != null) 'b'],
          totalVotes: 4,
        ),
        variantId: 'b',
      );
      final unrated = await withOwnMark(null);
      final markedTwo = await withOwnMark(2);
      final markedFive = await withOwnMark(5);

      // Hold the average and the row fixed. Each reference has a positive
      // marker control and supplies plain fill in the other marker's segment.
      expect(difference(unrated, markedTwo, 2), greaterThan(kVisiblyDifferent));
      expect(
        difference(unrated, markedFive, 5),
        greaterThan(kVisiblyDifferent),
      );
      for (var value = 1; value <= 5; value++) {
        final plain = value == 2 ? markedFive : markedTwo;
        expect(difference(unrated, plain, value), lessThan(kSameLook));
      }
    });

    testWidgets('a variant nobody rated shows a dash and an empty bar', (
      tester,
    ) async {
      _votes = [];
      final three = await shot(
        tester,
        _poll(
          [
            _v('a', _a, votes: 2, avg: 3),
            _v('b', _b, votes: 2, avg: 2, mine: 2),
          ],
          myVariantIds: ['b'],
          totalVotes: 2,
        ),
      );
      final none = await shot(
        tester,
        _poll(
          [
            _v('a', _a),
            _v('b', _b, votes: 2, avg: 2, mine: 2),
          ],
          myVariantIds: ['b'],
          totalVotes: 2,
        ),
      );

      expect(find.text('—'), findsOneWidget);
      for (final value in [1, 2, 3]) {
        expect(difference(none, three, value), greaterThan(kVisiblyDifferent));
      }
      for (final value in [4, 5]) {
        expect(difference(none, three, value), lessThan(kSameLook));
      }
    });

    for (final closed in [false, true]) {
      _semanticsTest(
        'the ${closed ? 'closed' : 'voted'} bar is read-only',
        (tester) async {
          await _pump(tester, voted(3), closed: closed);

          for (var value = 1; value <= 5; value++) {
            expect(ratingSegment(_a, value), findsNothing);
          }
          expect(ratingBar('a'), findsOneWidget);
          final bar = tester.getRect(ratingBar('a'));
          final before = (await RatingShot.take(tester)).pixels(bar);
          await tester.tapAt(barColumn(bar, 4).center);
          await tester.dragFrom(
            barColumn(bar, 1).center,
            barColumn(bar, 5).center - barColumn(bar, 1).center,
          );
          await tester.pumpAndSettle();

          expect(_votes, isEmpty);
          expect(find.text('3.0/5'), findsOneWidget);
          expect(find.text(_submit), findsNothing);
          final after = (await RatingShot.take(tester)).pixels(bar);
          expect(pixelDifference(before, after), lessThan(kSameLook));
        },
      );
    }

    testWidgets('voting and results use the same bar widget', (tester) async {
      _votes = [];
      await _pump(tester, _unvoted);
      expect(ratingBar('a'), findsOneWidget);
      expect(ratingBar('b'), findsOneWidget);
      final voting = tester.widget(ratingBar('a')).runtimeType;
      expect(find.byType(voting), findsNWidgets(2));

      await _pump(tester, voted(3));
      expect(find.byType(voting), findsOneWidget);
      expect(tester.widget(ratingBar('a')).runtimeType, voting);
    });
  });
}
