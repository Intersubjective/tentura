import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/my_work_filter_display_label.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_cards.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/typography_expectations.dart';
import 'my_work_test_support.dart';
import 'requests_title_test_support.dart';

const _openTitles = ['Garden project open-0', 'Garden project open-1'];

Finder get _list => find.byType(CustomScrollView);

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

/// One column at the reading width, never two cards side by side.
void _expectList(List<Rect> cards, Rect column, {required String reason}) {
  expect(column.width, lessThanOrEqualTo(560), reason: reason);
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

  testWidgets('Requests from the desk response stand in one 560 px column', (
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
            final column = tester.getRect(_list);
            expect(column.width, 560);
            expect(column.center.dx, closeTo(requestsDesktop.width / 2, 0.5));
            _expectList(cards, column, reason: 'A card takes the whole row');
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await desk.close();
          }
        },
      ),
    );
  });

  testWidgets(
    'the filter pane stands right before the cards, and the cards in the '
    'middle while the side gutter holds it',
    (tester) async {
      await mountRequests(
        tester,
        stubRequestsDesk(loadedRequests(inProgress: 2)),
        size: requestsDesktop,
      );
      for (final (width, centred) in [
        (1920.0, true),
        (1440.0, true),
        (944.0, false),
      ]) {
        tester.view.physicalSize = Size(width, 900);
        await tester.pumpAndSettle();
        final pane = tester.getRect(requestsFilterPane);
        final cards = tester.getRect(_list);
        final gap = tester.element(_list).tt.sectionGap;
        expect(pane.width, centred ? 240 : 184);
        expect(cards.width, 560);
        expect(cards.left - pane.right, closeTo(gap, 0.5));
        expect((cards.center.dx - width / 2).abs() < 0.5, centred);
        expect(pane.left, greaterThanOrEqualTo(0));
        expect(requestsChipRow, findsNothing);
        expect(tester.takeException(), isNull);
      }
      tester.view.physicalSize = requestsTablet;
      await tester.pumpAndSettle();
      expect(requestsFilterPane, findsNothing);
      expect(requestsChipRow, findsOneWidget);
      expect(tester.getSize(_list).width, 560);
    },
  );

  testWidgets('no filter word breaks in the narrowest pane (RU)', (
    tester,
  ) async {
    final desk = stubRequestsDesk(loadedRequests(inProgress: 1));
    await mountRequests(
      tester,
      desk,
      size: requestsDesktop,
      locale: const Locale('ru'),
    );
    tester.view.physicalSize = const Size(840, 900);
    await tester.pumpAndSettle();
    expect(requestsFilterPane, findsOneWidget);
    expect(tester.getSize(requestsFilterPane).width, 184);
    final texts = descendantOf(requestsFilterPane, find.byType(RichText));
    for (final element in texts.evaluate()) {
      final paragraph = element.renderObject! as RenderParagraph;
      final words = paragraph.text.toPlainText().split(RegExp(r'\s+'));
      for (final word in words) {
        final painter = TextPainter(
          text: TextSpan(text: word, style: paragraph.text.style),
          textDirection: TextDirection.ltr,
        )..layout();
        expect(
          painter.width,
          lessThanOrEqualTo(paragraph.constraints.maxWidth),
          reason: word,
        );
        painter.dispose();
      }
    }
  });

  testWidgets(
    'the filter pane has the title, summary, every filter, the draft count, '
    'sorting and scope without a menu',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final desk = stubRequestsDesk(
          loadedRequests(inProgress: 2, helping: 1, drafts: 3),
        );
        await mountRequests(tester, desk, size: requestsDesktop);
        Finder inPane(Finder finder) =>
            descendantOf(requestsFilterPane, finder);
        final l10n = L10nEn();
        expect(inPane(find.text(l10n.myWork)).hitTestable(), findsOneWidget);
        expect(
          inPane(find.text(l10n.myWorkSummaryInProgress(3))),
          findsOneWidget,
        );
        final rows = {
          l10n.myWorkFilterActive: MyWorkFilter.active,
          l10n.myWorkFilterHelping: MyWorkFilter.helpOffered,
          l10n.myWorkFilterDrafts: MyWorkFilter.drafts,
          l10n.myWorkFilterArchived: MyWorkFilter.archived,
        };
        Finder row(String label) => find.ancestor(
          of: requestsChip(label),
          matching: find.byType(TenturaListRow),
        );
        void expectSelected(String? label) {
          for (final other in rows.keys) {
            expect(
              tester.widget<TenturaListRow>(row(other)).selected,
              other == label,
              reason: other,
            );
          }
        }

        var top = 0.0;
        for (final label in rows.keys) {
          final rect = tester.getRect(row(label));
          expect(rect.top, greaterThanOrEqualTo(top), reason: label);
          expect(rect.height, greaterThanOrEqualTo(48), reason: label);
          top = rect.bottom;
          final badge = descendantOf(
            row(label),
            find.byType(TenturaCountBadge),
          );
          if (label == l10n.myWorkFilterDrafts) {
            expect(descendantOf(badge, find.text('3')), findsOneWidget);
          } else {
            expect(badge, findsNothing, reason: label);
          }
        }
        expectSelected(l10n.myWorkFilterActive);
        final firstRow = tester.getRect(row(l10n.myWorkFilterActive));
        for (final MapEntry(key: label, value: filter) in rows.entries.skip(
          1,
        )) {
          await tester.tap(requestsChip(label));
          await tester.pumpAndSettle();
          expect(desk.filters.last, filter);
          expectSelected(label);
          expect(
            tester.getRect(row(l10n.myWorkFilterActive)),
            firstRow,
            reason: 'choosing $label moves no row',
          );
        }

        Future<void> choose(String label) async {
          final radio = find.ancestor(
            of: inPane(find.text(label)),
            matching: find.byWidgetPredicate((w) => w is RadioListTile),
          );
          await tester.ensureVisible(radio);
          await tester.tap(radio);
          await tester.pumpAndSettle();
        }

        await choose(l10n.myWorkSortOldest);
        expect(desk.sorts, [MyWorkSort.oldest]);
        await choose(
          myWorkFilterDisplayLabel(
            l10n,
            MyWorkFilter.authored,
            forTopBarChip: false,
          ),
        );
        expect(desk.filters.last, MyWorkFilter.authored);
        expectSelected(null);
        await choose(l10n.myWorkScopeNone);
        expect(desk.filters.last, MyWorkFilter.active);
        expectSelected(l10n.myWorkFilterActive);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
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
          _expectList(cards, column, reason: reason);
          expect(tester.takeException(), isNull, reason: reason);
        }
      },
    );
  }

  for (final (chip, titles) in [
    ('Helping', ['Garden project help-0', 'Garden project help-1']),
    ('Drafts', ['Garden project draft-0', 'Garden project draft-1']),
  ]) {
    testWidgets('$chip keeps the single column on desktop', (
      tester,
    ) async {
      final desk = stubRequestsDesk(loadedRequests(helping: 2, drafts: 2));
      await mountRequests(tester, desk, size: requestsDesktop);
      await tester.tap(requestsChip(chip));
      await tester.pumpAndSettle();
      _expectList(
        await _cardRects(tester, titles),
        tester.getRect(_list),
        reason: chip,
      );
    });
  }

  testWidgets(
    'Every desk section and the archive share the column',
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
      _expectList(
        await _cardRects(tester, _openTitles),
        column,
        reason: 'In progress is a list',
      );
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
