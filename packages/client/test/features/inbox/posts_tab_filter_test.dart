// The Posts feed filters pinned/live Posts, authored Posts, drafts and archive.
// Draft counts live on the Drafts chip; an empty Active feed still offers its
// existing drafts action.
//
// Every test sends the real `myPosts` transport response through the mapper,
// PostsCubit and the real Conversations screen, at phone and desktop widths.
// UI copy is asserted verbatim in Russian.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/ui/bloc/posts_cubit.dart';

import '../../support/typography_expectations.dart';

import 'posts_filter_row_expectations.dart';
import 'posts_tab_wire_test_support.dart';
import '../../support/count_badge_expectations.dart';

const _pinned = 'Закреплённый пост Анны';
const _myLive = 'Мой живой пост';
const _otherLive = 'Чужой живой пост';
const _myArchived = 'Мой архивный пост';
const _otherArchived = 'Чужой архивный пост';
const _draftBike = 'Велосипед на выходные';
const _draftBooks = 'Книги для обмена';

const _published = [_pinned, _myLive, _otherLive, _myArchived, _otherArchived];
const _drafts = [_draftBike, _draftBooks];

/// Seven Posts: pinned, live and archived ones by the viewer and by others,
/// and two of the viewer's drafts (status 3).
List<Map<String, dynamic>> _mixedRows({bool withDrafts = true}) {
  final now = DateTime.now().toUtc();
  return [
    myPostsWireRow(
      id: 'Bpinned00001',
      excerpt: _pinned,
      lastActivityAt: now.subtract(const Duration(hours: 3)),
      pinnedAt: now.subtract(const Duration(hours: 1)),
      expiresAt: now.add(const Duration(hours: 20)),
    ),
    myPostsWireRow(
      id: 'Bmylive00001',
      excerpt: _myLive,
      isAuthor: true,
      lastActivityAt: now.subtract(const Duration(minutes: 10)),
      expiresAt: now.add(const Duration(hours: 30)),
    ),
    myPostsWireRow(
      id: 'Botherlive01',
      excerpt: _otherLive,
      lastActivityAt: now.subtract(const Duration(minutes: 20)),
      expiresAt: now.add(const Duration(hours: 40)),
    ),
    myPostsWireRow(
      id: 'Bmyarchive01',
      excerpt: _myArchived,
      isAuthor: true,
      lastActivityAt: now.subtract(const Duration(days: 4)),
      expiresAt: now.subtract(const Duration(days: 1)),
    ),
    myPostsWireRow(
      id: 'Botherarch01',
      excerpt: _otherArchived,
      lastActivityAt: now.subtract(const Duration(days: 5)),
      expiresAt: now.subtract(const Duration(days: 2)),
    ),
    if (withDrafts) ...[
      myPostsWireRow(
        id: 'Bdraftbike01',
        excerpt: _draftBike,
        isAuthor: true,
        status: 3,
        lastActivityAt: now.subtract(const Duration(minutes: 5)),
      ),
      myPostsWireRow(
        id: 'Bdraftbook01',
        excerpt: _draftBooks,
        isAuthor: true,
        status: 3,
        lastActivityAt: now.subtract(const Duration(hours: 2)),
      ),
    ],
  ];
}

/// Only Posts by others, and one draft: «Активные» shows two Posts, «Мои»
/// and «Архив» show nothing.
List<Map<String, dynamic>> _othersLiveAndOneDraft() {
  final now = DateTime.now().toUtc();
  return [
    myPostsWireRow(
      id: 'Botherlive01',
      excerpt: _otherLive,
      lastActivityAt: now.subtract(const Duration(minutes: 20)),
      expiresAt: now.add(const Duration(hours: 40)),
    ),
    myPostsWireRow(
      id: 'Bdraftbike01',
      excerpt: _draftBike,
      isAuthor: true,
      status: 3,
      lastActivityAt: now.subtract(const Duration(minutes: 5)),
    ),
  ];
}

/// Only archived Posts and drafts: «Активные» has no rows of its own.
List<Map<String, dynamic>> _archivedAndDrafts(int drafts) {
  final now = DateTime.now().toUtc();
  return [
    myPostsWireRow(
      id: 'Botherarch01',
      excerpt: _otherArchived,
      lastActivityAt: now.subtract(const Duration(days: 5)),
      expiresAt: now.subtract(const Duration(days: 2)),
    ),
    for (var i = 0; i < drafts; i++)
      myPostsWireRow(
        id: 'Bdraft0000$i',
        excerpt: _drafts[i],
        isAuthor: true,
        status: 3,
        lastActivityAt: now.subtract(Duration(minutes: 5 + i)),
      ),
  ];
}

void _expectShown(List<String> excerpts) {
  for (final excerpt in excerpts) {
    expect(postRowWith(excerpt), findsOneWidget, reason: '«$excerpt» listed');
  }
}

void _expectAbsent(List<String> excerpts) {
  for (final excerpt in excerpts) {
    expect(find.text(excerpt), findsNothing, reason: '«$excerpt» not listed');
  }
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'Unread marker: the Posts Drafts chip keeps its neutral collection count in ${brightness.name}',
      (tester) async {
        await withPostsTab(
          tester,
          size: const Size(375, 667),
          brightness: brightness,
          wire: PostsTabWire(_mixedRows()),
          body: (h) async {
            final badge = postsDraftBadge('Черновики', count: 2);
            final tt = tester.element(badge).tt;
            expectCountBadge(
              tester,
              badge: badge,
              count: '2',
              background: tt.neutralCounter,
              foreground: tt.onNeutralCounter,
            );
            expect(tester.takeException(), isNull);
          },
        );
      },
    );
  }

  _registerChromeTests();
  _registerReachabilityTests();
  for (final viewport in postsTabViewports) {
    group('Posts tab filter (${viewport.name})', () {
      testWidgets(
        'opens on «Активные»: pinned and live Posts, never drafts or archive',
        (tester) async {
          await withPostsTab(
            tester,
            size: viewport.size,
            wire: PostsTabWire(_mixedRows()),
            body: (h) async {
              _expectShown([_pinned, _myLive, _otherLive]);
              _expectAbsent([..._drafts, _myArchived, _otherArchived]);
              expect(
                selectedPostsChip('Активные'),
                findsOneWidget,
                reason: 'the selected chip starts on «Активные»',
              );
            },
          );
        },
      );

      testWidgets(
        'the shared filter row labels four chips in order and shows a neutral draft count',
        (tester) async {
          await withPostsTab(
            tester,
            size: viewport.size,
            locale: const Locale('en'),
            wire: PostsTabWire(_mixedRows()),
            body: (h) async {
              final pane = viewport.size.width >= 840;
              expect(postsChipRow, pane ? findsNothing : findsOneWidget);
              final chips = find.descendant(
                of: postsFilters,
                matching: find.byType(pane ? TenturaListRow : FilterChip),
              );
              expect(chips, findsNWidgets(4));
              const labels = ['Active', 'Mine', 'Drafts', 'Archived'];
              for (final label in labels) {
                expect(postsFilterChip(label), findsOneWidget);
              }
              for (var i = 1; i < labels.length; i++) {
                final previous = labels[i - 1];
                final next = labels[i];
                final offset =
                    tester.getTopLeft(postsFilterChip(next)) -
                    tester.getTopLeft(postsFilterChip(previous));
                expect(
                  pane ? offset.dy : offset.dx,
                  greaterThan(0),
                  reason: '$next must appear after $previous',
                );
              }
              expect(
                find.descendant(
                  of: postsFilters,
                  matching: find.byType(TenturaCountBadge),
                ),
                findsOneWidget,
              );
              final badge = postsDraftBadge('Drafts', count: 2);
              expect(h.cubit.state.drafts, hasLength(2));
              expect(badge, findsOneWidget);
              expect(
                find.descendant(of: badge, matching: find.text('2')),
                findsOneWidget,
              );
              final background = find.descendant(
                of: badge,
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is DecoratedBox &&
                      w.decoration is BoxDecoration &&
                      (w.decoration as BoxDecoration).color ==
                          tester.element(badge).tt.neutralCounter,
                ),
              );
              expect(background, findsOneWidget);
            },
          );
        },
      );

      testWidgets(
        "«Мои» lists the viewer's live and archived Posts, no drafts",
        (tester) async {
          await withPostsTab(
            tester,
            size: viewport.size,
            wire: PostsTabWire(_mixedRows()),
            body: (h) async {
              await pickPostsFilter(tester, current: 'Активные', next: 'Мои');

              expect(h.cubit.state.filter, PostsFilter.authored);
              expect(selectedPostsChip('Мои'), findsOneWidget);
              expect(selectedPostsChip('Активные'), findsNothing);
              _expectShown([_myLive, _myArchived]);
              _expectAbsent([
                _pinned,
                _otherLive,
                _otherArchived,
                ..._drafts,
              ]);
            },
          );
        },
      );

      testWidgets(
        "«Черновики» lists only the viewer's drafts, as draft rows",
        (tester) async {
          await withPostsTab(
            tester,
            size: viewport.size,
            wire: PostsTabWire(_mixedRows()),
            body: (h) async {
              await pickPostsFilter(
                tester,
                current: 'Активные',
                next: 'Черновики',
              );

              expect(selectedPostsChip('Черновики'), findsOneWidget);
              _expectShown(_drafts);
              _expectAbsent(_published);
              for (final excerpt in _drafts) {
                expect(
                  find.descendant(
                    of: postRowWith(excerpt),
                    matching: find.text('Черновик'),
                  ),
                  findsOneWidget,
                  reason: '«$excerpt» is labelled «Черновик»',
                );
              }
            },
          );
        },
      );

      testWidgets(
        '«Архив» lists only Posts whose lifetime ended, no live or drafts',
        (tester) async {
          await withPostsTab(
            tester,
            size: viewport.size,
            wire: PostsTabWire(_mixedRows()),
            body: (h) async {
              await pickPostsFilter(
                tester,
                current: 'Активные',
                next: 'Архив',
              );

              expect(selectedPostsChip('Архив'), findsOneWidget);
              _expectShown([_myArchived, _otherArchived]);
              _expectAbsent([_pinned, _myLive, _otherLive, ..._drafts]);
            },
          );
        },
      );

      testWidgets('switching back to «Активные» restores its rows', (
        tester,
      ) async {
        await withPostsTab(
          tester,
          size: viewport.size,
          wire: PostsTabWire(_mixedRows()),
          body: (h) async {
            await pickPostsFilter(tester, current: 'Активные', next: 'Архив');
            await pickPostsFilter(tester, current: 'Архив', next: 'Активные');

            expect(selectedPostsChip('Активные'), findsOneWidget);
            _expectShown([_pinned, _myLive, _otherLive]);
            _expectAbsent([..._drafts, _myArchived, _otherArchived]);
          },
        );
      });

      testWidgets('the Drafts chip shows no badge for a zero count', (
        tester,
      ) async {
        await withPostsTab(
          tester,
          size: viewport.size,
          wire: PostsTabWire(_mixedRows(withDrafts: false)),
          body: (h) async {
            expect(selectedPostsChip('Активные'), findsOneWidget);
            _expectShown([_pinned, _myLive, _otherLive]);
            expect(postsFilterChip('Черновики'), findsOneWidget);
            expect(postsDraftBadge('Черновики'), findsNothing);
            expect(
              find.textContaining('Черновики:', findRichText: true),
              findsNothing,
            );
          },
        );
      });

      testWidgets(
        'an empty «Активные» offers «Черновики (2)» in its empty state',
        (tester) async {
          await withPostsTab(
            tester,
            size: viewport.size,
            wire: PostsTabWire(_archivedAndDrafts(2)),
            body: (h) async {
              expect(selectedPostsChip('Активные'), findsOneWidget);
              expect(postsEmptyState, findsOneWidget);
              _expectAbsent([_otherArchived, ..._drafts]);
              final action = find.descendant(
                of: postsEmptyState,
                matching: find.text('Черновики (2)'),
              );
              expect(action, findsOneWidget);

              await tester.tap(action);
              await settlePostsTab(tester);

              expect(selectedPostsChip('Черновики'), findsOneWidget);
              _expectShown(_drafts);
            },
          );
        },
      );

      testWidgets('a filter with no rows shows an empty state, not a list', (
        tester,
      ) async {
        await withPostsTab(
          tester,
          size: viewport.size,
          wire: PostsTabWire(_othersLiveAndOneDraft()),
          body: (h) async {
            await pickPostsFilter(tester, current: 'Активные', next: 'Мои');
            expect(postsEmptyState, findsOneWidget);
            _expectAbsent([_otherLive, _draftBike]);

            await pickPostsFilter(tester, current: 'Мои', next: 'Архив');
            expect(postsEmptyState, findsOneWidget);
            _expectAbsent([_otherLive, _draftBike]);

            await pickPostsFilter(tester, current: 'Архив', next: 'Черновики');
            expect(postsEmptyState, findsNothing);
            _expectShown([_draftBike]);
          },
        );
      });

      testWidgets('with no drafts, «Черновики» shows an empty state', (
        tester,
      ) async {
        await withPostsTab(
          tester,
          size: viewport.size,
          wire: PostsTabWire(_mixedRows(withDrafts: false)),
          body: (h) async {
            await pickPostsFilter(
              tester,
              current: 'Активные',
              next: 'Черновики',
            );
            expect(postsEmptyState, findsOneWidget);
            _expectAbsent(_published);
          },
        );
      });
    });
  }
}

Finder _summary(Pattern copy) => find.descendant(
  of: find.byType(TenturaPageTitle),
  matching: find.textContaining(copy),
);

void _expectSummary(WidgetTester tester, Pattern copy) {
  final summary = _summary(copy);
  expect(summary.hitTestable(), findsOneWidget);
  final title = find.descendant(
    of: find.byType(TenturaPageTitle),
    matching: find.byWidgetPredicate(
      (w) => w is Text && (w.data == 'Posts' || w.data == 'Посты'),
    ),
  );
  expect(title.hitTestable(), findsOneWidget);
  expect(
    tester.getTopLeft(summary).dy,
    greaterThan(tester.getTopLeft(title).dy),
  );
}

Iterable<Map<String, dynamic>> _authoredRows(int count) {
  final now = DateTime.now().toUtc();
  return [
    for (var i = 0; i < count; i++)
      myPostsWireRow(
        id: 'Bauthored00$i',
        excerpt: 'Авторский пост $i',
        isAuthor: true,
        lastActivityAt: now.subtract(Duration(days: i)),
        // Mine includes the author's archived posts, too.
        expiresAt: now.add(Duration(hours: i == 2 ? -2 : 20)),
      ),
  ];
}

List<Map<String, dynamic>> get _twoActiveOneDraft => _mixedRows()
    .where(
      (row) =>
          row['rootExcerpt'] != _otherLive && row['rootExcerpt'] != _draftBooks,
    )
    .toList();

void _registerChromeTests() {
  group('Posts filter summaries', () {
    testWidgets(
      'Active counts pinned and live posts and Drafts counts saved drafts',
      (
        tester,
      ) async {
        await withPostsTab(
          tester,
          size: const Size(390, 844),
          locale: const Locale('en'),
          wire: PostsTabWire(_twoActiveOneDraft),
          body: (h) async {
            expect(h.cubit.state.visiblePosts, hasLength(2));
            expect(h.cubit.state.drafts, hasLength(1));
            _expectSummary(
              tester,
              RegExp(r'^2 active · each lasts up to 3 days$'),
            );
            await pickPostsFilter(tester, current: 'Active', next: 'Drafts');
            _expectSummary(tester, RegExp(r'^1 draft$'));
            expect(_summary('each lasts up to 3 days'), findsNothing);
          },
        );
      },
    );

    testWidgets(
      'Russian summaries count active posts and use the singular for one draft',
      (tester) async {
        await tester.runAsync(loadBundledBodyFont);
        await withPostsTab(
          tester,
          size: const Size(390, 844),
          wire: PostsTabWire(_twoActiveOneDraft),
          body: (h) async {
            expect(h.cubit.state.visiblePosts, hasLength(2));
            expect(h.cubit.state.drafts, hasLength(1));
            final activeCopy = RegExp(
              r'(?=.*(?:2\s+активн[а-яё]*|активн[а-яё]*:\s*2))'
              r'(?=.*до\s+(?:3|тр[её]х)\s+д(?:ней|ня|н\.)).+',
              caseSensitive: false,
            );
            _expectSummary(tester, activeCopy);
            await pickPostsFilter(
              tester,
              current: 'Активные',
              next: 'Черновики',
            );
            _expectSummary(
              tester,
              RegExp(r'^1\s+черновик$', caseSensitive: false),
            );
            expect(_summary(activeCopy), findsNothing);
          },
        );
      },
    );

    testWidgets(
      'Mine counts all three authored posts, including an archived post',
      (
        tester,
      ) async {
        await withPostsTab(
          tester,
          size: const Size(390, 844),
          locale: const Locale('en'),
          wire: PostsTabWire([
            ..._authoredRows(3),
            ..._twoActiveOneDraft.where((row) => row['isAuthor'] == false),
          ]),
          body: (h) async {
            expect(h.cubit.state.active, isNotEmpty);
            await pickPostsFilter(tester, current: 'Active', next: 'Mine');
            expect(h.cubit.state.visiblePosts, hasLength(3));
            _expectSummary(tester, RegExp(r'^3 by you$'));
          },
        );
      },
    );

    for (final (count, agreement) in [
      (1, '(пост(?![а-яё])|публикация|написан(?![а-яё])|ваш(?![а-яё]))'),
      (3, '(поста(?![а-яё])|публикации|написаны|ваших)'),
    ]) {
      testWidgets(
        'Mine uses Russian grammatical agreement for $count authored posts',
        (
          tester,
        ) async {
          await withPostsTab(
            tester,
            size: const Size(390, 844),
            wire: PostsTabWire(_authoredRows(count).toList()),
            body: (h) async {
              await pickPostsFilter(tester, current: 'Активные', next: 'Мои');
              expect(h.cubit.state.visiblePosts, hasLength(count));
              final copy = RegExp(
                '(?=.*$count)(?=.*$agreement)(?=.*(?:ва[мшс]|вы)).+',
                caseSensitive: false,
              );
              _expectSummary(tester, copy);
            },
          );
        },
      );
    }

    // Require a complete translation of both read-only access and its timing.
    const ruReadOnly = '(?:доступн[ыо] )?только для чтения';
    const ruTimeEnds = '(?:после окончания|по истечении) срока(?: действия)?';
    for (final (locale, active, archived, copy) in [
      (
        const Locale('en'),
        'Active',
        'Archived',
        RegExp(r'^Read-only after their time ends$'),
      ),
      (
        const Locale('ru'),
        'Активные',
        'Архив',
        RegExp(
          '^(?:$ruReadOnly $ruTimeEnds|$ruTimeEnds [—–-] $ruReadOnly)'
          r'\.?$',
          caseSensitive: false,
        ),
      ),
    ]) {
      for (final count in [0, 2]) {
        testWidgets(
          'Archived explains read-only access with $count posts in ${locale.languageCode}',
          (
            tester,
          ) async {
            await withPostsTab(
              tester,
              size: const Size(390, 844),
              locale: locale,
              wire: PostsTabWire(
                count == 0 ? _othersLiveAndOneDraft() : _mixedRows(),
              ),
              body: (h) async {
                await pickPostsFilter(tester, current: active, next: archived);
                expect(h.cubit.state.visiblePosts, hasLength(count));
                _expectSummary(tester, copy);
              },
            );
          },
        );
      }
    }
  });

  for (final (size, brightness, textScale) in [
    (const Size(375, 667), Brightness.light, 1.3),
    for (final size in [const Size(390, 844), const Size(1440, 900)])
      for (final brightness in Brightness.values) (size, brightness, 1.0),
  ]) {
    testWidgets(
      'Russian Posts lays out all filters at ${size.width.toInt()}×${size.height.toInt()} in ${brightness.name} mode at $textScale× text',
      (
        tester,
      ) async {
        await tester.runAsync(loadBundledBodyFont);
        await withPostsTab(
          tester,
          size: size,
          brightness: brightness,
          textScale: textScale,
          wire: PostsTabWire(_mixedRows()),
          body: (h) async {
            final heading = find.text('Посты');
            expect(heading.hitTestable(), findsOneWidget);
            final context = tester.element(heading);
            expect(Localizations.localeOf(context), const Locale('ru'));
            expect(MediaQuery.sizeOf(context), size);
            expect(
              MediaQuery.textScalerOf(context).scale(10),
              closeTo(10 * textScale, 0.001),
            );
            expect(Theme.of(context).brightness, brightness);
            expect(tester.takeException(), isNull, reason: 'Active must fit');

            if (textScale == 1.3) {
              final horizontal = find.descendant(
                of: postsChipRow,
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is Scrollable &&
                      axisDirectionToAxis(w.axisDirection) == Axis.horizontal,
                ),
              );
              expect(horizontal, findsOneWidget);
              final position = tester
                  .state<ScrollableState>(horizontal)
                  .position;
              expect(position.maxScrollExtent, greaterThan(0));
              final before = position.pixels;
              await tester.drag(horizontal, const Offset(-240, 0));
              await settlePostsTab(tester);
              expect(position.pixels, greaterThan(before));
              expect(
                tester.takeException(),
                isNull,
                reason: 'The chip row must scroll without overflow',
              );
            }

            var current = 'Активные';
            for (final (label, filter) in [
              ('Мои', PostsFilter.authored),
              ('Черновики', PostsFilter.drafts),
              ('Архив', PostsFilter.archived),
              ('Активные', PostsFilter.active),
            ]) {
              await pickPostsFilter(tester, current: current, next: label);
              expect(h.cubit.state.filter, filter);
              expect(heading.hitTestable(), findsOneWidget);
              expect(
                tester.takeException(),
                isNull,
                reason: '«$label» must fit',
              );
              current = label;
            }
          },
        );
      },
    );
  }
}

const _englishFilters = ['Active', 'Mine', 'Drafts', 'Archived'];
const _russianFilters = ['Активные', 'Мои', 'Черновики', 'Архив'];
const _narrowPhone = Size(320, 568);

Map<String, double> _expectIntactLabels(
  WidgetTester tester,
  List<String> labels,
) {
  final sizes = <String, double>{};
  for (final label in labels) {
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: postsFilterChip(label),
        matching: find.text(label),
      ),
    );
    expect(paragraph.text.toPlainText(), label);
    expect(paragraph.didExceedMaxLines, isFalse, reason: label);
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: label.length),
    );
    expect(boxes.map((box) => box.top).toSet(), hasLength(1), reason: label);
    expect(
      paragraph.size.width + 0.01,
      greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(double.infinity)),
      reason: 'the full word $label fits without clipping',
    );
    final logicalSize = paragraph.textScaler.scale(
      paragraph.text.style!.fontSize!,
    );
    final transform = paragraph.getTransformTo(null);
    sizes[label] =
        (MatrixUtils.transformPoint(transform, Offset(0, logicalSize)) -
                MatrixUtils.transformPoint(transform, Offset.zero))
            .distance;
  }
  final badge = postsDraftBadge(labels[2], count: 1);
  expect(find.descendant(of: badge, matching: find.text('1')), findsOneWidget);
  expect(
    find.descendant(of: postsChipRow, matching: find.byType(FittedBox)),
    findsNothing,
  );
  return sizes;
}

void _registerReachabilityTests() {
  group('Posts filter chip reachability', () {
    for (final (size, locale, labels) in [
      (_narrowPhone, const Locale('en'), _englishFilters),
      (_narrowPhone, const Locale('ru'), _russianFilters),
      (const Size(375, 667), const Locale('ru'), _russianFilters),
    ]) {
      testWidgets(
        'keeps one-draft filters legible and reachable at '
        '${size.width.toInt()}×${size.height.toInt()} ${locale.languageCode}',
        (tester) async {
          await tester.runAsync(loadBundledBodyFont);
          late Map<String, double> tabletFontSizes;
          await withPostsTab(
            tester,
            size: const Size(800, 1280),
            locale: locale,
            wire: oneDraftPostsWire(),
            body: (_) async {
              final row = PostsFilterRowProbe(tester, labels);
              tabletFontSizes = _expectIntactLabels(tester, labels);
              if (locale.languageCode == 'en') {
                expect(row.horizontal?.maxScrollExtent ?? 0, 0);
                labels.forEach(row.expectVisible);
                row
                  ..recordFades('all chips fit on a tablet')
                  ..expectRecordedFades();
              }
            },
          );
          await withPostsTab(
            tester,
            size: size,
            locale: locale,
            wire: oneDraftPostsWire(),
            body: (h) async {
              final row = PostsFilterRowProbe(tester, labels);
              final active = labels.first;
              final archived = labels.last;
              expect(selectedPostsChip(active), findsOneWidget);
              expect(postRowWith(activeFilterFixturePost), findsOneWidget);
              expect(find.text(archivedFilterFixturePost), findsNothing);
              final phoneFontSizes = _expectIntactLabels(tester, labels);
              for (final label in labels) {
                // The global paint transforms include different translations.
                expect(
                  phoneFontSizes[label],
                  closeTo(tabletFontSizes[label]!, 0.01),
                  reason: '$label keeps its tablet painted font size',
                );
              }
              expect(row.horizontal?.extentBefore ?? 0, closeTo(0, 0.01));
              row
                ..expectVisible(active)
                ..recordFades('at the start');
              final reached = labels.where(row.isFullyVisible).toSet();
              await row.dragToEdge(end: true);
              row
                ..expectVisible(archived)
                ..recordFades('at the end');
              reached.addAll(labels.where(row.isFullyVisible));
              for (final label in labels.where(
                (label) => !reached.contains(label),
              )) {
                // A wider row may reveal a middle chip only at an intermediate
                // scroll offset, not at either endpoint.
                await row.dragToReveal(label);
                row.expectVisible(label);
              }
              await row.dragToEdge(end: true);

              if (size == _narrowPhone) {
                final verticalOffset = row.vertical.pixels;
                await tester.tap(row.chip(archived).hitTestable());
                await settlePostsTab(tester);
                expect(h.cubit.state.filter, PostsFilter.archived);
                expect(selectedPostsChip(archived), findsOneWidget);
                expect(postRowWith(archivedFilterFixturePost), findsOneWidget);
                expect(find.text(activeFilterFixturePost), findsNothing);
                row
                  ..expectVisible(archived)
                  ..recordFades('after selecting Archived');

                // Tap Active directly if already hittable, including when
                // partly clipped; otherwise bring it within reach by touch.
                if (row.chip(active).hitTestable().evaluate().isEmpty) {
                  await row.dragToReveal(active);
                }
                await tester.tap(row.chip(active).hitTestable());
                await settlePostsTab(tester);
                expect(h.cubit.state.filter, PostsFilter.active);
                expect(selectedPostsChip(active), findsOneWidget);
                expect(postRowWith(activeFilterFixturePost), findsOneWidget);
                expect(find.text(archivedFilterFixturePost), findsNothing);
                row.expectVisible(active);
                expect(row.vertical.pixels, verticalOffset);
                row.recordFades('after selecting Active');
              }
              await row.dragToEdge(end: false);
              row.recordFades('back at the start');
              expect(tester.takeException(), isNull);
              row.expectRecordedFades();
            },
          );
        },
      );
    }

    testWidgets(
      'large Russian text signals hidden chips and swaps the cue on drag',
      (tester) async {
        await tester.runAsync(loadBundledBodyFont);
        await withPostsTab(
          tester,
          size: const Size(375, 667),
          textScale: 1.3,
          wire: oneDraftPostsWire(),
          body: (_) async {
            final row = PostsFilterRowProbe(tester, _russianFilters);
            expect(selectedPostsChip(_russianFilters.first), findsOneWidget);
            expect(row.horizontal?.maxScrollExtent, greaterThan(0.5));
            expect(row.horizontal?.extentBefore, closeTo(0, 0.01));
            row.recordFades('start at 1.3× text');
            await row.dragToEdge(end: true);
            row
              ..expectVisible(_russianFilters.last)
              ..recordFades('end at 1.3× text');
            await row.dragToEdge(end: false);
            row
              ..expectVisible(_russianFilters.first)
              ..recordFades('return to start at 1.3× text');
            expect(tester.takeException(), isNull);
            row.expectRecordedFades();
          },
        );
      },
    );
  });
}
