// A poll card: a range poll is rated on one bar of five numbered segments per
// option; the results of every poll type are rows of value, text and bar.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_poll_card.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/range_poll_wire_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import 'support/poll_rating_bar.dart';
import 'support/poll_result_row.dart';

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

/// A poll as the server sends it.
RoomPollData _poll(
  List<_Variant> variants, {
  PollType type = PollType.range,
  List<String> myVariantIds = const [],
  int totalVotes = 0,
}) => RoomPollData.tryParse(
  jsonEncode({
    'id': 'poll-1',
    'question': 'Насколько это полезно?',
    'pollType': type.name,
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
  bool author = false,
  ThemeData? theme,
  Size size = kPhoneSurface,
  bool reduceMotion = false,
  bool settle = true,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    RepaintBoundary(
      key: ratingShotKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme ?? TenturaTheme.light(),
        locale: locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) => MediaQuery(
          data:
              MediaQuery.of(
                context,
              ).copyWith(
                textScaler: TextScaler.linear(textScale),
                disableAnimations: reduceMotion,
              ),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: RoomPollCard(
              poll: poll,
              isClosed: closed,
              isAuthor: author,
              onVote: (ids, {score}) => _votes.add('${ids.single}:$score'),
            ),
          ),
        ),
      ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
}

/// A card whose poll the test can replace in place, through [builder]'s
/// `setState`.
Future<void> _pumpHost(
  WidgetTester tester,
  StatefulWidgetBuilder builder,
) async {
  await tester.binding.setSurfaceSize(kPhoneSurface);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(body: StatefulBuilder(builder: builder)),
    ),
  );
  await tester.pumpAndSettle();
}

/// No score counter: the only digits on a voting card are the ones on its
/// segments, there is no «—» placeholder, and no score sits beside an option's
/// name ([variantRowEnd] is the last text on that line).
void _expectNoScoreCounter(WidgetTester tester) {
  expect(find.text('—'), findsNothing);
  for (var value = 1; value <= 5; value++) {
    expect(find.text('$value'), findsNWidgets(_variantCount(tester)));
  }
  for (final name in [_a, _b, _c]) {
    if (find.text(name).evaluate().isNotEmpty) {
      expect(
        variantRowEnd(tester, name),
        isNot(matches(r'^(—|[1-5])$')),
        reason: 'no score beside $name',
      );
    }
  }
}

int _variantCount(WidgetTester tester) =>
    tester.widget<RoomPollCard>(find.byType(RoomPollCard)).poll.variants.length;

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
  // Real glyph widths: the test font's square glyphs are far wider.
  setUpAll(loadBundledBodyFont);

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
  });

  for (final (locale, size, theme, of, low, high) in [
    (
      const Locale('ru'),
      kPhoneSurface,
      TenturaTheme.dark(),
      'из',
      'против',
      'очень за',
    ),
    (
      const Locale('en'),
      const Size(1440, 900),
      TenturaTheme.light(),
      'of',
      'against',
      'strongly for',
    ),
  ]) {
    _semanticsTest(
      'each voting bar has localized endpoint captions (${locale.languageCode})',
      (tester) async {
        await _pump(tester, _unvoted, locale: locale, size: size, theme: theme);
        for (final option in [_a, _b]) {
          expect(ratingSegment(option, 1, of: of), findsOneWidget);
          expect(ratingSegment(option, 5, of: of), findsOneWidget);
        }
        expectRatingCaptions(
          tester,
          options: const [('a', _a), ('b', _b)],
          against: low,
          stronglyFor: high,
        );
      },
    );
  }

  group('Numbers on the voting segments', () {
    void expectDigits(WidgetTester tester) {
      for (final (id, variant) in [('a', _a), ('b', _b)]) {
        for (var value = 1; value <= 5; value++) {
          final digit = find.descendant(
            of: ratingBar(id),
            matching: find.text('$value'),
          );
          expect(digit, findsOneWidget, reason: '$variant $value');
          final segment = tester.getRect(ratingSegment(variant, value));
          final center = tester.getCenter(digit);
          expect(center.dx, moreOrLessEquals(segment.center.dx, epsilon: 1.5));
          expect(center.dy, moreOrLessEquals(segment.center.dy, epsilon: 1.5));
        }
      }
    }

    _semanticsTest('every segment shows its value, chosen or not', (
      tester,
    ) async {
      await _pump(tester, _unvoted);
      expectDigits(tester);

      await _rate(tester, _a, 4);
      expectDigits(tester);
    });

    for (final (name, theme) in [
      ('light', TenturaTheme.light()),
      ('dark', TenturaTheme.dark()),
    ]) {
      _semanticsTest(
        'digits are painted readably on filled and empty segments ($name)',
        (tester) async {
          await _pump(tester, _unvoted, theme: theme);

          // All segments empty first, then segments 1 to 4 filled.
          for (final chosen in [null, 4]) {
            if (chosen != null) await _rate(tester, _a, chosen);
            final shot = await RatingShot.take(tester);

            for (var value = 1; value <= 5; value++) {
              final digit = find.descendant(
                of: ratingBar('a'),
                matching: find.text('$value'),
              );
              expect(digit, findsOneWidget);
              final color = DefaultTextStyle.of(
                tester.element(digit),
              ).style.merge(tester.widget<Text>(digit).style).color!;
              final segment = tester.getRect(ratingSegment(_a, value));
              final rgba = shot
                  .pixels(
                    Rect.fromLTWH(
                      segment.left + 4,
                      tester.getCenter(digit).dy,
                      1,
                      1,
                    ),
                    from: 0,
                    to: 1,
                  )
                  .single;
              final background = Color.fromARGB(
                255,
                (rgba >> 24) & 0xff,
                (rgba >> 16) & 0xff,
                (rgba >> 8) & 0xff,
              );
              final shown = Color.alphaBlend(color, background);
              final light = shown.computeLuminance() + 0.05;
              final dark = background.computeLuminance() + 0.05;
              final contrast = light > dark ? light / dark : dark / light;
              expect(contrast, greaterThanOrEqualTo(4.5), reason: '$value');

              // The digit is on top of the fill, not covered by it.
              final inside = shot.pixels(
                tester.getRect(digit),
                from: 0,
                to: 1,
              );
              expect(
                inside.any(
                  (p) =>
                      (((p >> 24) & 0xff) - (shown.r * 255)).abs() < 12 &&
                      (((p >> 16) & 0xff) - (shown.g * 255)).abs() < 12 &&
                      (((p >> 8) & 0xff) - (shown.b * 255)).abs() < 12,
                ),
                isTrue,
                reason: 'digit $value is visible',
              );
            }
          }
        },
      );
    }
  });

  group('Choosing a score', () {
    _semanticsTest(
      'only the bar shows the choice: segments fill up to it, no counter',
      (tester) async {
        await _pump(tester, _unvoted);
        _expectNoScoreCounter(tester);
        expect(selectedRatings(tester, _a), isEmpty);
        final rects = [
          for (var value = 1; value <= 5; value++)
            tester.getRect(ratingSegment(_a, value)),
        ];
        final empty = await RatingShot.take(tester);

        await _rate(tester, _a, 4);

        _expectNoScoreCounter(tester);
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

      expect(selectedRatings(tester, _a), isEmpty);
      expect(_submitEnabled(tester), isFalse);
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
        expect(selectedRatings(tester, _a), [3]);
        await gesture.moveTo(at(5));
        await tester.pump();
        expect(selectedRatings(tester, _a), [5]);
        await gesture.moveTo(Offset(1, y));
        await tester.pump();
        expect(selectedRatings(tester, _a), [1]);
        await gesture.moveTo(Offset(374, y));
        await tester.pump();
        expect(selectedRatings(tester, _a), [5]);
        await gesture.up();
        await tester.pumpAndSettle();

        expect(selectedRatings(tester, _a), [5]);
        expect(selectedRatings(tester, _b), isEmpty);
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

        // A drag, not a tap: it starts on the chosen segment, leaves it and
        // comes back, so the tap-again-clears rule does not apply.
        final gesture = await tester.startGesture(at(4));
        await gesture.moveTo(at(2));
        await tester.pump();
        await gesture.moveTo(at(4));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(selectedRatings(tester, _a), [4]);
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
          expect(selectedRatings(tester, _b, of: of), isEmpty);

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

      _expectNoScoreCounter(tester);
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
      expect(selectedRatings(tester, _b), isEmpty);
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

  group('Poll option corner shapes', () {
    const longOption =
        'Подготовить материалы для встречи, обсудить вопросы '
        'с участниками и отправить всем список следующих шагов';

    for (final (label, option, wraps) in [
      ('one-line option', _a, false),
      ('wrapped option', longOption, true),
    ]) {
      testWidgets('own-vote fill has inset corners for a $label', (
        tester,
      ) async {
        await _pump(
          tester,
          _poll(
            [_v('a', option, votes: 1), _v('b', _b, votes: 1)],
            type: PollType.single,
            myVariantIds: ['a'],
            totalVotes: 2,
          ),
        );

        final chosen = find.text(option);
        final unchosen = find.text(_b);
        expect(chosen, findsOneWidget);
        expect(unchosen, findsOneWidget);
        expect(tester.takeException(), isNull);
        final paragraph = tester.renderObject<RenderParagraph>(chosen);
        final lineTops = paragraph
            .getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: option.length),
            )
            .map((box) => box.top)
            .toSet();
        expect(paragraph.didExceedMaxLines, isFalse);
        expect(
          lineTops,
          wraps ? hasLength(greaterThanOrEqualTo(3)) : hasLength(1),
        );

        final tint = Theme.of(
          tester.element(chosen),
        ).colorScheme.primaryContainer.withValues(alpha: 0.4);
        final filledBoxes = find.descendant(
          of: find.byType(RoomPollCard),
          matching: find.byWidgetPredicate(
            (widget) => switch (widget) {
              DecoratedBox(decoration: BoxDecoration(:final color)) =>
                color != null && color.a > 0,
              _ => false,
            },
          ),
        );
        // Ignore shared card backgrounds; inspect the fill behind each option.
        Set<Element> backgrounds(Finder option) =>
            find.ancestor(of: option, matching: filledBoxes).evaluate().toSet();
        final chosenBackgrounds = backgrounds(chosen);
        final unchosenBackgrounds = backgrounds(unchosen);
        expect(
          unchosenBackgrounds.difference(chosenBackgrounds),
          isEmpty,
          reason: 'The other option has no fill of its own',
        );
        final ownOnly = chosenBackgrounds.difference(unchosenBackgrounds);
        expect(ownOnly, hasLength(1));
        final decoration =
            (ownOnly.single.widget as DecoratedBox).decoration as BoxDecoration;
        expect(decoration.color, tint);
        expect(
          decoration.borderRadius,
          BorderRadius.circular(TenturaRadii.inset),
        );
      });
    }

    for (final type in [PollType.single, PollType.multiple]) {
      testWidgets('${type.name}: unvoted options keep pill-shaped ink', (
        tester,
      ) async {
        await _pump(tester, _poll([_v('a', _a), _v('b', _b)], type: type));

        for (final option in [_a, _b]) {
          final ink = find.ancestor(
            of: find.text(option),
            matching: find.descendant(
              of: find.byType(RoomPollCard),
              matching: find.byType(InkWell),
            ),
          );
          expect(ink, findsOneWidget);
          expect(
            tester.widget<InkWell>(ink).borderRadius,
            BorderRadius.circular(tester.element(ink).tt.buttonRadius),
            reason: option,
          );
        }
      });
    }
  });

  group('Poll results', () {
    const sun = 'Воскресенье';
    const sat = 'Суббота';
    const fri = 'Пятница';
    const names = [sun, sat, fri];

    /// Results of a poll with three votes, as the server sends them: options
    /// with 2, 1 and 0 votes; a range poll averages 4.2, 2.0 and nothing.
    RoomPollData results(
      PollType type, {
      Set<int> mine = const {0},
      List<String> optionNames = names,
      List<int> votes = const [2, 1, 0],
    }) => RoomPollData.tryParse(
      jsonEncode({
        'id': 'poll-1',
        'question': 'Когда встречаемся?',
        'pollType': type.name,
        'isAnonymous': true,
        'allowRevote': true,
        'myVariantIds': [for (final i in mine) 'v$i'],
        'totalVotes': 3,
        'variants': [
          for (var i = 0; i < 3; i++)
            {
              'id': 'v$i',
              'description': optionNames[i],
              'votesCount': votes[i],
              'avgScore': type == PollType.range && votes[i] > 0
                  ? [4.2, 2.0, 3.0][i]
                  : null,
              if (type == PollType.range && mine.contains(i))
                ...ownScoreFields([4, 2, 1][i]),
            },
        ],
      }),
    )!;

    List<String> values(PollType type) =>
        type == PollType.range ? ['4.2', '2.0', '—'] : ['67%', '33%', '0%'];

    List<double> fractions(PollType type) =>
        type == PollType.range ? [0.84, 0.4, 0] : [2 / 3, 1 / 3, 0];

    Future<List<ResultBar>> bars(WidgetTester tester) async {
      final found = <ResultBar>[];
      for (final name in names) {
        final bar = await readResultBar(tester, name);
        expect(bar, isNotNull, reason: 'a bar under $name');
        found.add(bar!);
      }
      return found;
    }

    for (final type in [PollType.single, PollType.multiple]) {
      testWidgets('${type.name}: option ink keeps its button radius before the '
          'own vote fill appears', (tester) async {
        await _pump(tester, results(type, mine: {}));

        for (final name in names) {
          final ink = find.ancestor(
            of: find.text(name),
            matching: find.byType(InkWell),
          );
          expect(ink, findsOneWidget);
          expect(tester.widget<InkWell>(ink).onTap, isNotNull);
          expect(
            tester.widget<InkWell>(ink).borderRadius,
            BorderRadius.circular(999),
          );
        }
      });
    }

    testWidgets('own vote fill encloses the wrapped text and its result bar', (
      tester,
    ) async {
      const longOption =
          'Встретимся в воскресенье после обеда у главного '
          'входа в городской парк и вместе прогуляемся до набережной';
      await _pump(
        tester,
        results(PollType.single, optionNames: [longOption, sat, fri]),
        size: const Size(320, 667),
        textScale: 1.3,
      );

      expect(tester.takeException(), isNull);
      final option = find.text(longOption);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: option, matching: find.byType(RichText)),
      );
      final lines = paragraph.getBoxesForSelection(
        TextSelection(
          baseOffset: 0,
          extentOffset: paragraph.text.toPlainText().length,
        ),
      );
      expect(
        lines.map((box) => box.top).toSet().length,
        greaterThanOrEqualTo(3),
      );
      expect(paragraph.didExceedMaxLines, isFalse);

      final background = resultBackground(tester, option);
      final bar = find.descendant(
        of: background,
        matching: find.byType(LinearProgressIndicator),
      );
      expect(bar, findsOneWidget);
      expect(
        tester.getRect(bar).top,
        greaterThanOrEqualTo(tester.getRect(option).bottom),
      );
      final fill = tester.getRect(background);
      for (final (content, label) in [
        (option, 'option text'),
        (bar, 'result bar'),
      ]) {
        final rect = tester.getRect(content);
        expect(
          fill.intersect(rect),
          rect,
          reason: 'The fill surrounds the $label',
        );
      }
      final color = Theme.of(
        tester.element(background),
      ).colorScheme.primaryContainer;
      final decoration = resultDecoration(tester, background);
      expect(decoration.color, color.withValues(alpha: 0.4));
      expect(decoration.borderRadius, BorderRadius.circular(16));
    });

    for (final type in PollType.values) {
      testWidgets('${type.name}: only my option gets the own vote fill, '
          'without moving the option text', (tester) async {
        await _pump(tester, results(type, mine: {1}));

        final left = tester.getRect(find.text(sun)).left;
        final own = resultBackground(tester, find.text(sat));
        final cs = Theme.of(tester.element(own)).colorScheme;
        for (final name in names) {
          final option = find.text(name);
          final background = resultBackground(tester, option);
          final padding = find.descendant(
            of: background,
            matching: find.ancestor(of: option, matching: find.byType(Padding)),
          );
          expect(padding, findsOneWidget);
          expect(
            tester.widget<Padding>(padding).padding,
            EdgeInsets.all(tester.element(background).tt.tightGap * 2),
            reason: name,
          );
          expect(
            tester.getRect(option).left,
            closeTo(left, 0.01),
            reason: name,
          );
          expect(
            resultDecoration(tester, background).color,
            name == sat ? cs.primaryContainer.withValues(alpha: 0.4) : null,
            reason: name,
          );
        }
        expect(
          resultDecoration(tester, own).borderRadius,
          BorderRadius.circular(16),
        );
      });

      testWidgets(
        '${type.name}: the value stands in one column left of the option text',
        (tester) async {
          await _pump(tester, results(type));

          final lefts = <double>[];
          for (var i = 0; i < 3; i++) {
            final value = find.text(values(type)[i]);
            expect(value, findsOneWidget);
            final valueRect = tester.getRect(value);
            final option = tester.getRect(find.text(names[i]));
            expect(valueRect.right, lessThanOrEqualTo(option.left));
            expect(valueRect.top, lessThan(option.bottom));
            expect(valueRect.bottom, greaterThan(option.top));
            lefts.add(option.left);
          }
          expect(lefts.toSet(), hasLength(1));
          expect(find.textContaining('/5'), findsNothing);

          // The column does not follow the width of its values.
          await _pump(
            tester,
            results(type, votes: [3, 0, 0]),
          );
          for (final name in names) {
            expect(tester.getRect(find.text(name)).left, lefts.first);
          }
        },
      );

      testWidgets(
        '${type.name}: values are whole on one line at 320 px, text scale 1.3',
        (tester) async {
          await _pump(
            tester,
            results(type, votes: [3, 0, 0]),
            size: const Size(320, 800),
            textScale: 1.3,
          );

          expect(tester.takeException(), isNull);
          for (final value
              in type == PollType.range ? ['4.2', '—'] : ['100%', '0%']) {
            final finder = find.text(value);
            expect(finder, findsWidgets);
            for (var i = 0; i < finder.evaluate().length; i++) {
              final paragraph = tester.renderObject<RenderParagraph>(
                find.descendant(
                  of: finder.at(i),
                  matching: find.byType(RichText),
                ),
              );
              expect(paragraph.didExceedMaxLines, isFalse);
              expect(
                paragraph.size.width + 0.5,
                greaterThanOrEqualTo(
                  paragraph.getMaxIntrinsicWidth(double.infinity),
                ),
                reason: '«$value» is cut off or wrapped',
              );
              expect(
                tester.getRect(finder.at(i)).right,
                lessThanOrEqualTo(tester.getRect(find.text(sun)).left),
              );
            }
          }
        },
      );

      testWidgets(
        '${type.name}: a rounded bar under the text shows the share',
        (tester) async {
          await _pump(tester, results(type));
          final found = await bars(tester);

          final track = found[2].runs.single.color;
          final expected = fractions(type);
          for (var i = 0; i < 3; i++) {
            final bar = found[i];
            final reason = names[i];
            expect(
              bar.top,
              greaterThanOrEqualTo(tester.getRect(find.text(names[i])).bottom),
              reason: reason,
            );
            expect(bar.thickness, greaterThanOrEqualTo(6), reason: reason);
            expect(bar.holes, 0, reason: '$reason: one continuous bar');
            expect(bar.strays, 0, reason: '$reason: no dividers or markers');
            expect(
              bar.runs,
              hasLength(expected[i] == 0 ? 1 : 2),
              reason: '$reason: only a fill and a track',
            );
            expect(bar.roundedLeft, isTrue, reason: reason);
            expect(bar.roundedRight, isTrue, reason: reason);
            expect(
              bar.fraction(track),
              closeTo(expected[i], 0.02),
              reason: reason,
            );
            if (expected[i] > 0) {
              expect(bar.runs.last.color, track, reason: reason);
              expect(bar.runs.first.color, isNot(track), reason: reason);
            }
          }
        },
      );

      for (final mine in [
        {0},
        if (type != PollType.single) {0, 1},
      ]) {
        testWidgets(
          '${type.name}: a check marks each of ${mine.length} own choices',
          (tester) async {
            await _pump(tester, results(type, mine: mine));

            for (var i = 0; i < 3; i++) {
              expect(
                checksInRow(tester, names, names[i]),
                mine.contains(i) ? 1 : 0,
                reason: names[i],
              );
            }
            for (final icon in kStateIcons) {
              expect(find.byIcon(icon), findsNothing);
            }
          },
        );
      }

      testWidgets(
        '${type.name}: no check for a viewer who did not vote',
        (tester) async {
          await _pump(tester, results(type, mine: {}), closed: true);

          expect(find.text(values(type).first), findsOneWidget);
          for (final name in names) {
            expect(checksInRow(tester, names, name), 0, reason: name);
          }
          for (final icon in kStateIcons) {
            expect(find.byIcon(icon), findsNothing);
          }
        },
      );

      testWidgets(
        '${type.name}: each row has a small secondary vote count',
        (tester) async {
          await _pump(tester, results(type));
          final cs = TenturaTheme.light().colorScheme;
          TextStyle style(String text) {
            final finder = find.text(text);
            expect(finder, findsOneWidget);
            return DefaultTextStyle.of(
              tester.element(finder),
            ).style.merge(tester.widget<Text>(finder).style);
          }

          for (var i = 0; i < 3; i++) {
            final count = style('(${[2, 1, 0][i]})');
            expect(count.fontSize, lessThan(style(names[i]).fontSize!));
            expect(count.color, cs.onSurfaceVariant);
          }
        },
      );

      for (final (locale, closed, total) in [
        (const Locale('en'), false, '3 votes'),
        (const Locale('ru'), false, '3 голоса'),
        (const Locale('en'), true, 'Poll closed · 3 votes'),
        (const Locale('ru'), true, 'Опрос закрыт · 3 голоса'),
      ]) {
        testWidgets(
          '${type.name}: the ${closed ? 'closed' : 'open'} total stands once, '
          'under the list (${locale.languageCode})',
          (tester) async {
            await _pump(
              tester,
              results(type),
              locale: locale,
              closed: closed,
            );

            final totals = find.textContaining(
              locale.languageCode == 'ru' ? '3 голоса' : '3 votes',
            );
            expect(totals, findsOneWidget);
            expect(tester.widget<Text>(totals).data, total);
            final last = await readResultBar(tester, fri);
            expect(last, isNotNull);
            expect(
              tester.getRect(totals).top,
              greaterThanOrEqualTo(last!.top + last.thickness),
            );
          },
        );
      }
    }

    testWidgets('every poll type renders its rows with one row widget, '
        'declared by the poll card or its rating bar', (tester) async {
      // The row is one of the two poll widgets, or a class beside them: not
      // a layout wrapper, and not a widget in a parallel file.
      final declared = {
        for (final file in ['room_poll_card', 'room_poll_rating_bar'])
          ...RegExp(
                r'class\s+(\w+)(?:<[^>]*>)?\s+extends\s+State(?:less|ful)Widget',
              )
              .allMatches(
                File(
                  'lib/features/beacon_threads/ui/widget/$file.dart',
                ).readAsStringSync(),
              )
              .map((match) => match[1]!),
      }..remove('RoomPollCard');

      var shared = declared;
      for (final type in PollType.values) {
        await _pump(tester, results(type));
        for (final name in names) {
          final rows = <String>{};
          tester.element(find.text(name)).visitAncestorElements((element) {
            final widget = element.widget;
            if (widget is RoomPollCard) return false;
            final rowType = '${widget.runtimeType}';
            // One instance per option, so it is the row and not the list.
            if (find.byType(widget.runtimeType).evaluate().length ==
                names.length) {
              rows.add(rowType);
            }
            return true;
          });
          shared = shared.intersection(rows);
          expect(
            shared,
            isNotEmpty,
            reason: '${type.name}, $name: one row widget for every poll type',
          );
        }
      }
    });

    testWidgets('a range option nobody rated has a dash and an empty bar', (
      tester,
    ) async {
      await _pump(tester, results(PollType.range));

      expect(find.text('—'), findsOneWidget);
      final found = await bars(tester);
      expect(found[2].runs, hasLength(1));
      expect(found[2].runs.single.color, found[0].runs.last.color);
    });

    for (final closed in [false, true]) {
      _semanticsTest(
        'the ${closed ? 'closed' : 'voted'} results are read-only',
        (tester) async {
          await _pump(tester, results(PollType.range), closed: closed);
          final before = await bars(tester);

          for (var value = 1; value <= 5; value++) {
            expect(ratingSegment(sun, value), findsNothing);
          }
          final bar = before.first;
          final y = bar.top + bar.thickness / 2;
          await tester.tapAt(Offset(bar.left + bar.width * 0.7, y));
          await tester.dragFrom(
            Offset(bar.left + 2, y),
            Offset(bar.width - 4, 0),
          );
          await tester.pumpAndSettle();

          expect(_votes, isEmpty);
          expect(find.text(_submit), findsNothing);
          expect(find.text('4.2'), findsOneWidget);
          final after = await bars(tester);
          expect(
            after.first.fraction(after[2].runs.single.color),
            closeTo(0.84, 0.02),
          );
        },
      );
    }
  });

  group('Result bars growing', () {
    const options = ['Суббота', 'Воскресенье'];

    /// Two options with 2 and 1 of 3 votes (averages 4.2 and 2.0 in a range
    /// poll), so that both bars have something to grow to.
    RoomPollData poll(PollType type, {required bool voted}) =>
        RoomPollData.tryParse(
          jsonEncode({
            'id': 'poll-1',
            'question': 'Когда встречаемся?',
            'pollType': type.name,
            'isAnonymous': true,
            'allowRevote': true,
            'myVariantIds': [if (voted) 'v0'],
            'totalVotes': voted ? 3 : 0,
            'variants': [
              for (var i = 0; i < 2; i++)
                {
                  'id': 'v$i',
                  'description': options[i],
                  'votesCount': voted ? 2 - i : 0,
                  'avgScore': voted && type == PollType.range
                      ? [4.2, 2.0][i]
                      : null,
                },
            ],
          }),
        )!;

    List<double> ends(PollType type) =>
        type == PollType.range ? [0.84, 0.4] : [2 / 3, 1 / 3];

    /// Filled shares of each option's bar over successive frames, the current
    /// one first, until nothing is scheduled. The last one is the settled bar.
    Future<List<List<double>>> frames(WidgetTester tester) async {
      final read = [for (final _ in options) <ResultBar>[]];
      for (var frame = 0; frame < 200; frame++) {
        for (var i = 0; i < options.length; i++) {
          final bar = await readResultBar(tester, options[i]);
          expect(bar, isNotNull, reason: '${options[i]}, frame $frame');
          read[i].add(bar!);
        }
        if (!tester.binding.hasScheduledFrame) break;
        await tester.pump(const Duration(milliseconds: 16));
      }
      for (var i = 0; i < options.length; i++) {
        // A settled bar is partly filled, so its right end is the track.
        expect(read[i].last.runs, hasLength(2), reason: options[i]);
      }
      return [
        for (final bars in read)
          [for (final bar in bars) bar.fraction(bars.last.runs.last.color)],
      ];
    }

    void expectGrowth(List<List<double>> shares, PollType type) {
      for (var i = 0; i < options.length; i++) {
        final end = ends(type)[i];
        final reason = '${options[i]}: ${shares[i]}';
        expect(shares[i].first, 0, reason: reason);
        expect(shares[i].last, closeTo(end, 0.02), reason: reason);
        expect(
          shares[i].where((s) => s > 0.03 && s < end - 0.03),
          isNotEmpty,
          reason: reason,
        );
      }
    }

    void expectSettled(List<List<double>> shares, PollType type) {
      for (var i = 0; i < options.length; i++) {
        expect(
          shares[i],
          everyElement(closeTo(ends(type)[i], 0.02)),
          reason: options[i],
        );
      }
    }

    for (final type in PollType.values) {
      testWidgets(
        '${type.name}: every bar grows from zero when the card opens with '
        'results',
        (tester) async {
          await _pump(tester, poll(type, voted: true), settle: false);

          expectGrowth(await frames(tester), type);
        },
      );

      testWidgets(
        '${type.name}: a rebuild with the same data keeps the settled bars',
        (tester) async {
          var current = poll(type, voted: true);
          late StateSetter rebuild;
          await _pumpHost(tester, (context, setState) {
            rebuild = setState;
            return RoomPollCard(poll: current, onVote: (_, {score}) {});
          });

          // Equal data in a new instance, as a server refresh delivers it.
          rebuild(() => current = poll(type, voted: true));
          await tester.pump();

          expectSettled(await frames(tester), type);
        },
      );

      testWidgets(
        '${type.name}: reduce motion shows the final lengths at once',
        (tester) async {
          await _pump(
            tester,
            poll(type, voted: true),
            settle: false,
            reduceMotion: true,
          );

          expect(tester.hasRunningAnimations, isFalse);
          expectSettled(await frames(tester), type);
        },
      );

      testWidgets(
        '${type.name}: every bar grows from zero right after the viewer votes',
        (tester) async {
          final semantics = tester.ensureSemantics();
          try {
            var current = poll(type, voted: false);
            await _pumpHost(
              tester,
              (context, setState) => RoomPollCard(
                poll: current,
                onVote: (_, {score}) =>
                    setState(() => current = poll(type, voted: true)),
              ),
            );

            switch (type) {
              case PollType.single:
                await tester.tap(find.text(options.first));
              case PollType.multiple:
                await tester.tap(find.text(options.first));
                await tester.pumpAndSettle();
                await tester.tap(find.text('Submit'));
              case PollType.range:
                await tester.tap(ratingSegment(options.first, 4, of: 'of'));
                await tester.pumpAndSettle();
                await tester.tap(find.text('Submit ratings'));
            }
            await tester.pump();

            expectGrowth(await frames(tester), type);
          } finally {
            semantics.dispose();
          }
        },
      );
    }
  });
}
