import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_cards.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/typography_expectations.dart';
import 'my_work_test_support.dart';
import 'requests_title_test_support.dart';

const _minimumGridWidth = 2 * 440 + 12;
const _openTitles = ['Garden project open-0', 'Garden project open-1'];

// Measure the scroll viewport *inside* the column. The column's outer Align
// can report the width of the whole pane, including the empty side gutters.
Finder get _list => descendantOf(
  find.byType(TenturaContentColumn),
  find.byType(CustomScrollView),
);

Finder _card(String title) => find.ancestor(
  of: find.text(title),
  matching: find.byType(MyWorkCardRouter),
);

ScrollController _controller(WidgetTester tester) =>
    tester.widget<CustomScrollView>(_list).controller!;

Future<void> _reveal(WidgetTester tester, Finder target) async {
  final controller = _controller(tester);
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find.byWidgetPredicate(
      (widget) => widget is Scrollable && widget.controller == controller,
    ),
  );
  await tester.pumpAndSettle();
  expect(target, findsOneWidget);
}

Future<List<Rect>> _cardRects(
  WidgetTester tester,
  List<String> titles, {
  Finder Function(String title) cardFor = _card,
}) async {
  final rects = <Rect>[];
  for (final title in titles) {
    final card = cardFor(title);
    if (card.evaluate().isEmpty) await _reveal(tester, card);
    expect(card, findsOneWidget, reason: 'Missing Request: $title');
    // Slivers may lazily build the second card after scrolling. Compare the
    // cards in list coordinates so scrolling cannot make two rows look aligned.
    rects.add(
      tester.getRect(card).shift(Offset(0, _controller(tester).offset)),
    );
  }
  return rects;
}

// Finished and Archived use the full painted card shell as the row. The
// TenturaListRow nested inside it is only the inset header and action.
Finder _finishedRow(String title) => find.ancestor(
  of: find.text(title),
  matching: find.byType(BeaconCardShell),
);

void _expectGrid(List<Rect> cards, {required String reason}) {
  expect(cards[0].top, closeTo(cards[1].top, 0.01), reason: reason);
  expect(cards[0].left, isNot(closeTo(cards[1].left, 0.01)), reason: reason);
  expect(cards[0].overlaps(cards[1]), isFalse, reason: reason);
}

void _expectList(List<Rect> cards, Rect column, {required String reason}) {
  expect(cards[0].top, isNot(closeTo(cards[1].top, 0.01)), reason: reason);
  for (final card in cards) {
    expect(card.left, closeTo(column.left, 0.01), reason: reason);
    expect(card.right, closeTo(column.right, 0.01), reason: reason);
  }
}

Map<String, Object?> _aggregate(String type) => {
  '__typename': '${type}_aggregate',
  'aggregate': {'__typename': '${type}_aggregate_fields', 'count': 0},
};

Map<String, Object?> _wireRequest(int index) => {
  '__typename': 'beacon',
  'id': 'Bproject0000$index',
  'title': _openTitles[index],
  'description': '',
  'needs': '',
  'tags': '',
  'status': BeaconStatus.open.smallintValue,
  'kind': 0,
  'forward_policy': 0,
  'cover_source': 0,
  'is_discoverable': true,
  'created_at': '2026-09-27T12:00:00Z',
  'updated_at': '2026-09-27T12:00:00Z',
  'status_changed_at': '2026-09-27T12:00:00Z',
  'beacon_images': <Object>[],
  'decision_admitted_helpers': <Object>[],
  'help_offers': <Object>[],
  'active_help_offers': <Object>[],
  'participant_help_offers': <Object>[],
  'admitted_helpers': <Object>[],
  'help_offers_aggregate': _aggregate('beacon_help_offer'),
  'unanswered_help_offers': _aggregate('beacon_help_offer'),
  'admitted_helpers_aggregate': _aggregate('beacon_admitted_helper'),
  'author': {
    '__typename': 'user',
    'id': requestsTestViewerId,
    'display_name': requestsTestViewerName,
    'description': '',
    'scores': <Object>[],
  },
};

void main() {
  setUpRequestsTitleTests();
  setUpAll(loadBundledBodyFont);

  testWidgets('Requests from the desk response share a wide desktop row', (
    tester,
  ) async {
    final sent = <WireSent>[];
    final attention = buildStubAttentionCase();
    addTearDown(attention.dispose);
    await tester.runAsync(
      () => withRemoteWire(
        {
          'MyWorkInit': {
            '__typename': 'query_root',
            'authoredNonArchived': [_wireRequest(0), _wireRequest(1)],
            'helpOfferedNonArchived': <Object>[],
            'obligationBeacons': <Object>[],
            'archivedIdHints': <Object>[],
          },
          'MyWorkLastActivityEvent': {
            '__typename': 'query_root',
            'myWorkLastActivityEvent': <Object>[],
          },
        },
        sent,
        (remote) async {
          final desk = MyWorkCubit(
            userId: requestsTestViewerId,
            myWorkCase: buildTestMyWorkCase(
              repo: MyWorkRepository(remote),
              attentionCase: attention,
            ),
          );
          try {
            final loaded = await desk.stream
                .firstWhere((state) => state.firstLoadDone || state.hasError)
                .timeout(const Duration(seconds: 8));
            expect(loaded.loadError, isNull);
            expect(
              sent.map((entry) => entry.operationName),
              contains('MyWorkInit'),
            );
            await mountRequests(tester, desk, size: requestsDesktop);
            expect(find.text(L10nEn().myWorkSectionInProgress), findsOneWidget);
            final cards = await _cardRects(tester, _openTitles);
            expect(tester.getSize(_list).width, greaterThanOrEqualTo(960));
            _expectGrid(
              cards,
              reason: 'Both In progress cards belong on one row',
            );
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await desk.close();
          }
        },
      ),
    );
  });

  testWidgets(
    'In progress stays in a list when the 1024px window has a narrow content pane',
    (tester) async {
      final desk = stubRequestsDesk(loadedRequests(inProgress: 2));
      // Safe-area gutters reduce the pane without changing the window size
      // or making it report a compact window class.
      tester.view.padding = const FakeViewPadding(left: 96, right: 96);
      addTearDown(tester.view.resetPadding);
      await mountRequests(tester, desk, size: const Size(1024, 768));

      final narrowColumn = tester.getRect(_list);
      expect(narrowColumn.width, lessThan(_minimumGridWidth));
      _expectList(
        await _cardRects(tester, _openTitles),
        narrowColumn,
        reason: 'Two 440px cards and their gutter do not fit the measured pane',
      );

      // A wide pane must actually admit the grid; a permanent list is not
      // responsive and would otherwise pass the narrow-pane assertion.
      _controller(tester).jumpTo(0);
      tester.view.resetPadding();
      tester.view.physicalSize = requestsDesktop;
      await tester.pumpAndSettle();
      _expectGrid(
        await _cardRects(tester, _openTitles),
        reason:
            'The same Requests fit side by side once the pane is wide enough',
      );
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'In progress reflows on a phone and at large text scales (${brightness.name})',
      (tester) async {
        final desk = stubRequestsDesk(loadedRequests(inProgress: 2));
        await mountRequests(tester, desk, brightness: brightness);

        for (final (size, scale) in [
          (requestsPhone, 1.0),
          (requestsDesktop, 1.5),
          (requestsDesktop, 2.0),
          (requestsDesktop, 1.3),
        ]) {
          _controller(tester).jumpTo(0);
          tester.view.physicalSize = size;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          await tester.pumpAndSettle();

          final column = tester.getRect(_list);
          final cards = await _cardRects(tester, _openTitles);
          final reason =
              '${size.width}px window, ${column.width}px list, ${scale}× text';
          if (scale == 1.3) {
            _expectGrid(cards, reason: reason);
          } else {
            _expectList(cards, column, reason: reason);
          }
          expect(tester.takeException(), isNull, reason: reason);
        }
      },
    );
  }

  for (final (chip, titles) in [
    ('Helping', ['Garden project help-0', 'Garden project help-1']),
    ('Drafts', ['Garden project draft-0', 'Garden project draft-1']),
  ]) {
    testWidgets('$chip shows two Requests side by side on desktop', (
      tester,
    ) async {
      final desk = stubRequestsDesk(loadedRequests(helping: 2, drafts: 2));
      await mountRequests(tester, desk, size: requestsDesktop);
      await tester.tap(requestsChip(chip));
      await tester.pumpAndSettle();
      final width = tester.getSize(_list).width;
      final cards = await _cardRects(tester, titles);
      _expectGrid(cards, reason: '$chip admits a grid on a wide desk');
      if (chip == 'Helping') {
        for (final card in cards) {
          expect(card.width, lessThanOrEqualTo((width - 12) / 2 + 1));
        }
      }
    });
  }

  testWidgets(
    'Only In progress uses a grid among the desk sections and archive',
    (
      tester,
    ) async {
      const finishedTitles = [
        'Garden project finished-0',
        'Garden project finished-1',
      ];
      final state = loadedRequests(inProgress: 2, needsYou: 2, finished: 2);
      final desk = stubRequestsDesk(
        state.copyWith(
          archivedCards: [
            for (final card in state.nonArchivedCards.where(
              (c) => c.isFinishedCard,
            ))
              card.copyWith(
                kind: MyWorkCardKind.authoredArchived,
                viewerArchived: true,
              ),
          ],
        ),
      );
      await mountRequests(tester, desk, size: requestsDesktop);
      final column = tester.getRect(_list);
      expect(find.text(L10nEn().myWorkSectionNeedsYou), findsOneWidget);
      _expectList(
        await _cardRects(tester, [
          'Garden project review-0',
          'Garden project review-1',
        ]),
        column,
        reason: 'Needs you keeps the full row for decisions',
      );
      final inProgress = await _cardRects(tester, _openTitles);
      _expectList(
        await _cardRects(tester, finishedTitles, cardFor: _finishedRow),
        column,
        reason: 'Finished stays a list',
      );
      _controller(tester).jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(requestsChip('Archived'));
      await tester.pumpAndSettle();
      expect(
        find.text('Archived requests are hidden from your desk.'),
        findsOneWidget,
      );
      _expectList(
        await _cardRects(tester, finishedTitles, cardFor: _finishedRow),
        tester.getRect(_list),
        reason: 'Archived stays a list',
      );
      _expectGrid(inProgress, reason: 'Only In progress uses two columns');
    },
  );

  for (final size in [requestsDesktop, requestsPhone]) {
    for (final scale in [1.3, 2.0]) {
      testWidgets(
        'In progress titles and excerpts align and titles can wrap '
        'at ${size.width.toInt()}px and ${scale}×',
        (tester) async {
          const excerpt = 'Tools are ready';
          final state = loadedRequests(inProgress: 2);
          final cards = [
            for (final card in state.nonArchivedCards)
              card.copyWith(
                beacon: card.beacon.copyWith(
                  title:
                      '${card.beacon.title} — Volunteers for the community garden',
                ),
                roomLatestMessageText: excerpt,
                roomLatestMessageAuthorId: 'neighbor',
                roomLatestMessageAuthorName: 'Nina',
              ),
          ];
          await mountRequests(
            tester,
            stubRequestsDesk(state.copyWith(nonArchivedCards: cards)),
            size: size,
            textScale: scale,
          );
          for (final card in cards) {
            final title = find.text(card.beacon.title);
            final routedCard = _card(card.beacon.title);
            if (routedCard.evaluate().isEmpty)
              await _reveal(tester, routedCard);
            expect(title, findsOneWidget);
            final message = descendantOf(
              routedCard,
              find.textContaining(excerpt),
            );
            expect(message, findsOneWidget);
            expect(tester.takeException(), isNull);
            expect(tester.widget<Text>(title).maxLines, isNot(1));
            expect(
              tester.getTopLeft(title).dx,
              closeTo(tester.getTopLeft(message).dx, 0.01),
            );
          }
        },
      );
    }
  }

  testWidgets(
    'Russian phone layout shows active and finished Requests without overflow',
    (
      tester,
    ) async {
      final state = loadedRequests(inProgress: 1, finished: 1);
      const titles = ['Помощь в саду', 'Ремонт скамейки'];
      await usePhoneSurface(tester);
      await mountRequests(
        tester,
        stubRequestsDesk(
          state.copyWith(
            nonArchivedCards: [
              for (var i = 0; i < titles.length; i++)
                state.nonArchivedCards[i].copyWith(
                  beacon: state.nonArchivedCards[i].beacon.copyWith(
                    title: titles[i],
                  ),
                ),
            ],
          ),
        ),
        size: kPhoneSurface,
        locale: const Locale('ru'),
        textScale: 1.3,
      );
      final screen = find.byType(MyWorkScreen);
      expectRussianPhoneTypography(tester, screen);
      final l10n = L10n.of(tester.element(screen))!;
      for (final (index, label) in [
        l10n.myWorkSectionInProgress,
        l10n.myWorkSectionFinished,
      ].indexed) {
        await _reveal(tester, find.text(label));
        await _reveal(tester, find.text(titles[index]));
        expect(find.text(titles[index]).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );
}
