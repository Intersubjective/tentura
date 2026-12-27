import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/ui/bloc/posts_cubit.dart';
import 'package:tentura/features/inbox/ui/widget/posts_tab_view.dart';
import 'package:tentura/features/post_view/ui/post_remaining_label.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/phone_surface.dart';

import 'post_feed_card_test_support.dart';
import 'posts_russian_copy.dart';
import 'posts_tab_wire_test_support.dart';

final _now = DateTime.utc(2030);
const _root = 'Root message';

PostSummary _post({bool isAuthor = false}) => PostSummary(
  id: 'Bpost00000001',
  authorId: 'Uauthor000001',
  authorName: 'QA Alice',
  rootExcerpt: _root,
  lastActivityAt: _now,
  expiresAt: _now.add(const Duration(hours: 18)),
  isAuthor: isAuthor,
);

Finder _inside(Finder card, Finder child) =>
    find.descendant(of: card, matching: child);

Finder get _verticalFeed => _inside(
  find.byType(PostsTabView),
  find.byWidgetPredicate(
    (widget) =>
        widget is Scrollable && widget.axisDirection == AxisDirection.down,
  ),
);

Future<void> _expectUnclipped(WidgetTester tester, Finder text) async {
  expect(text, findsOneWidget);
  await tester.ensureVisible(text);
  await tester.pump();
  expectVisibleOnSurface(tester, text);
  final paragraph = tester.renderObject<RenderParagraph>(text);
  expect(
    paragraph.didExceedMaxLines,
    isFalse,
    reason: 'Must render in full: ${paragraph.text.toPlainText()}',
  );
  expect(tester.takeException(), isNull);
}

const _reviewViewports = [
  (Size(390, 844), Brightness.light),
  (Size(390, 844), Brightness.dark),
  (Size(1440, 900), Brightness.light),
  (Size(1440, 900), Brightness.dark),
];

void main() {
  var clock = _now;
  setUp(() {
    clock = _now;
    RelativeTimestampTicker.debugClock = () => clock;
  });
  tearDown(() => RelativeTimestampTicker.debugClock = null);

  group('Active and Mine Posts feed layout', () {
    final viewports = [
      for (final (size, brightness) in _reviewViewports) ...[
        (size, brightness, const Locale('en'), 1.0),
        (size, brightness, const Locale('ru'), 1.3),
      ],
      for (final brightness in Brightness.values)
        for (final scale in [1.3, 2.0])
          (kPhoneSurface, brightness, const Locale('ru'), scale),
    ];
    for (final (size, brightness, locale, scale) in viewports) {
      testWidgets(
        'Active and Mine fit at $size in $brightness, $locale at $scale× text',
        (tester) async {
          final l10n = lookupL10n(locale);
          final ru = locale.languageCode == 'ru';
          final warningBody = ru ? 'Сбор у вокзала' : 'Meet at the station';
          final neutralBody = ru ? 'Фото с прогулки' : 'A photo from the walk';
          const photo = 'https://example.test/cover.jpg';

          await withPostsTab(
            tester,
            size: size,
            locale: locale,
            brightness: brightness,
            textScale: scale,
            withHomeRail: size.width >= 1440,
            clock: () => clock,
            wire: PostsTabWire([
              myPostsWireRow(
                  id: 'Bpostexpiring1',
                  excerpt: warningBody,
                  lastActivityAt: clock,
                  expiresAt: clock.add(const Duration(hours: 2)),
                )
                ..['authorName'] = 'Александра Константинопольская'
                ..['forwardedByName'] = 'Joris'
                ..['mutedForever'] = true
                ..['participantCount'] = 1
                ..['replyCount'] = 3
                ..['unreadCount'] = 1,
              myPostsWireRow(
                  id: 'Bpostneutral01',
                  excerpt: neutralBody,
                  lastActivityAt: clock.subtract(const Duration(minutes: 5)),
                  expiresAt: clock.add(const Duration(days: 2)),
                  isAuthor: true,
                )
                ..['rootImageUrl'] = photo
                ..['rootImageUrls'] = [photo]
                ..['rootImageCount'] = 1,
            ]),
            body: (_) async {
              Finder inside(String excerpt, Finder child) =>
                  _inside(postRowWith(excerpt), child);
              Future<void> checkCard(
                String excerpt,
                String label, {
                required bool warn,
              }) async {
                final pill = inside(excerpt, find.byType(TenturaLifetimePill));
                expect(pill, findsOneWidget);
                expect(
                  find.ancestor(
                    of: pill,
                    matching: find.byType(PostLifetimeTicker),
                  ),
                  findsOneWidget,
                );
                expect(
                  tester.widget<TenturaLifetimePill>(pill).state.warn,
                  warn,
                );
                final lifetime = find.descendant(
                  of: pill,
                  matching: find.text(label),
                );
                final tt = tester.element(pill).tt;
                expect(
                  tester
                      .renderObject<RenderParagraph>(lifetime)
                      .text
                      .style
                      ?.color,
                  warn ? tt.warn : tt.textMuted,
                );

                for (final text in [
                  find.text(excerpt),
                  lifetime,
                  inside(excerpt, find.text(ru ? ruOpen : 'Open')),
                ]) {
                  await _expectUnclipped(tester, text);
                }
                expect(tester.takeException(), isNull);
              }

              await checkCard(
                warningBody,
                ru ? 'осталось 2 ч' : '2 h left',
                warn: true,
              );
              expect(
                inside(
                  warningBody,
                  find.text(
                    ru
                        ? ruForwardedViaJoris
                        : l10n.postCardForwardedVia('Joris'),
                  ),
                ),
                findsOneWidget,
              );
              expect(
                inside(
                  warningBody,
                  find.byIcon(Icons.notifications_off_outlined),
                ),
                findsOneWidget,
              );
              expect(
                inside(warningBody, find.byType(TenturaPhoto)),
                findsNothing,
              );

              expect(
                inside(warningBody, find.byIcon(Icons.forum_outlined)),
                findsNothing,
              );

              // The second card may be outside the sliver's build range on
              // the small, enlarged phone. Reveal it before inspecting it.
              await tester.scrollUntilVisible(
                find.text(neutralBody),
                160,
                scrollable: _verticalFeed,
              );
              await checkCard(
                neutralBody,
                ru ? 'осталось 2 д' : '2 d left',
                warn: false,
              );
              expect(
                inside(neutralBody, find.byType(TenturaPhoto)),
                findsOneWidget,
              );
              expect(
                inside(
                  neutralBody,
                  find.byIcon(Icons.notifications_off_outlined),
                ),
                findsNothing,
              );
              final ownership = inside(
                neutralBody,
                find.text(l10n.postConversationYours),
              );
              expect(ownership, findsOneWidget);

              // The sliver can discard the filter row while the footer of
              // the second card is visible. Scroll it back into the tree.
              if (find.byKey(PostsFilterPane.paneKey).evaluate().isEmpty) {
                await tester.scrollUntilVisible(
                  postsChipRow,
                  -160,
                  scrollable: _verticalFeed,
                );
              }
              await tester.pump();
              await pickPostsFilter(
                tester,
                current: l10n.postsFilterActive,
                next: l10n.postsFilterAuthored,
              );
              expect(postRowWith(neutralBody), findsOneWidget);
              expect(postRowWith(warningBody), findsNothing);
              expect(
                _inside(
                  find.byType(PostsTabView),
                  find.byType(TenturaTechCard),
                ),
                findsOneWidget,
              );
              await checkCard(
                neutralBody,
                ru ? 'осталось 2 д' : '2 d left',
                warn: false,
              );
              expect(
                ownership,
                findsNothing,
                reason: 'Mine already identifies the author',
              );
            },
          );
        },
      );
    }
  });

  group('Russian Posts card copy at doubled text size', () {
    for (final brightness in Brightness.values) {
      for (final warn in [true, false]) {
        final tone = warn ? 'warning' : 'neutral';
        testWidgets('the $tone card fits body, lifetime and Open in $brightness', (
          tester,
        ) async {
          final excerpt = warn
              ? 'Сбор у вокзала в семь. Встречаемся у главного входа, рядом с часами.'
              : 'Фото с прогулки. Мы дошли до озера и вернулись в город на автобусе.';
          final row = myPostsWireRow(
            id: 'Bpostexpiring1',
            excerpt: excerpt,
            lastActivityAt: clock,
            expiresAt: clock.add(
              warn ? const Duration(hours: 2) : const Duration(days: 2),
            ),
            isAuthor: !warn,
          );
          if (warn) {
            row['authorName'] = 'Александра Константинопольская';
            row['forwardedByName'] = 'Joris';
            row['mutedForever'] = true;
            row['participantCount'] = 1;
            row['replyCount'] = 3;
            row['unreadCount'] = 1;
          } else {
            const photo = 'https://example.test/cover.jpg';
            row['rootImageUrl'] = photo;
            row['rootImageUrls'] = [photo];
            row['rootImageCount'] = 1;
          }
          await withPostsTab(
            tester,
            size: kPhoneSurface,
            locale: const Locale('ru'),
            brightness: brightness,
            textScale: 2,
            wire: PostsTabWire([row]),
            clock: () => clock,
            body: (_) async {
              final card = postRowWith(excerpt);
              expect(card, findsOneWidget);
              final pill = _inside(card, find.byType(TenturaLifetimePill));
              expect(pill, findsOneWidget);
              expect(tester.widget<TenturaLifetimePill>(pill).state.warn, warn);
              final lifetime = _inside(
                pill,
                find.text(warn ? 'осталось 2 ч' : 'осталось 2 д'),
              );
              final open = _inside(card, find.text(ruOpen));
              await _expectUnclipped(tester, lifetime);
              await _expectUnclipped(tester, open);
              await _expectUnclipped(tester, _inside(card, find.text(excerpt)));
            },
          );
        });
      }
    }
  });

  testWidgets(
    'The visible Posts countdown switches to warning without reloading',
    (
      tester,
    ) async {
      const excerpt = 'Meet at the station';
      final wire = PostsTabWire([
        myPostsWireRow(
          id: 'Bpostexpiring1',
          excerpt: excerpt,
          lastActivityAt: clock,
          expiresAt: clock.add(const Duration(hours: 3, minutes: 30)),
        ),
      ]);
      await withPostsTab(
        tester,
        size: const Size(390, 844),
        locale: const Locale('en'),
        wire: wire,
        clock: () => clock,
        fakeTime: true,
        body: (_) async {
          final pill = _inside(
            postRowWith(excerpt),
            find.byType(TenturaLifetimePill),
          );
          expect(
            find.ancestor(of: pill, matching: find.byType(PostLifetimeTicker)),
            findsOneWidget,
          );
          final text = _inside(pill, find.byType(Text));
          final tokens = tester.element(pill).tt;
          expect(tester.widget<TenturaLifetimePill>(pill).state.warn, isFalse);
          expect(tester.widget<Text>(text).style?.color, tokens.textMuted);
          final fetchCount = wire.calls('MyPosts').length;

          clock = clock.add(const Duration(hours: 1));
          await tester.pump(RelativeTimeClock.period);

          expect(tester.widget<TenturaLifetimePill>(pill).state.warn, isTrue);
          expect(tester.widget<Text>(text).style?.color, tokens.warn);
          expect(wire.calls('MyPosts'), hasLength(fetchCount));
          expect(tester.widget<Text>(text).data, '2 h left');
        },
      );
    },
  );

  group('Draft, archive and empty Posts feed layout', () {
    const ru = Locale('ru');
    const en = Locale('en');
    final now = DateTime(2026, 12, 5, 12).toUtc();
    final expiry = DateTime(2026, 12, 4, 12).toUtc();
    final draft = myPostsWireRow(
      id: 'Bdraft000001',
      excerpt: '',
      lastActivityAt: now.subtract(const Duration(hours: 2)),
      isAuthor: true,
      status: BeaconStatus.draft.smallintValue,
    );
    const expiredExcerpt = 'Сбор у вокзала';
    const closedExcerpt = 'Встреча уже прошла';
    Map<String, dynamic> completed(BeaconStatus status, String excerpt) =>
        myPostsWireRow(
          id: 'Bcompleted${status.smallintValue}',
          excerpt: excerpt,
          lastActivityAt: expiry.subtract(const Duration(hours: 2)),
          expiresAt: expiry,
          status: status.smallintValue,
        )..['authorName'] = 'Александра Константинопольская';
    final viewports = [
      for (final brightness in Brightness.values)
        (kPhoneSurface, brightness, ru),
      for (final (size, brightness) in _reviewViewports)
        for (final locale in [ru, en]) (size, brightness, locale),
    ];
    for (final (size, brightness, locale) in viewports) {
      final russian = locale == ru;
      final scale = russian ? 1.3 : 1.0;
      final l10n = lookupL10n(locale);
      testWidgets(
        'Draft, archived, closed and empty feeds fit at $size in $brightness, $locale at $scale× text',
        (
          tester,
        ) async {
          clock = now;
          final missingCopy = <String>[];
          void visible(Finder finder, String description) {
            if (finder.evaluate().isEmpty) {
              missingCopy.add(description);
            } else {
              expectVisibleOnSurface(tester, finder);
            }
          }

          Future<void> checkScreen(
            List<Map<String, dynamic>> rows,
            Future<void> Function() body,
          ) => withPostsTab(
            tester,
            size: size,
            locale: locale,
            brightness: brightness,
            textScale: scale,
            withHomeRail: size.width >= 1440,
            clock: () => now,
            wire: PostsTabWire(rows),
            body: (_) async {
              expect(postsFilters, findsOneWidget);
              await body();
              expect(tester.takeException(), isNull);
            },
          );
          Finder text(String copy) => find.text(copy, findRichText: true);
          final viewLabel = russian ? ruView : 'View';
          final view = find.widgetWithText(TextButton, viewLabel);
          final active = l10n.postsFilterActive;
          final archive = l10n.postsTabArchive;
          await checkScreen(
            [draft, completed(BeaconStatus.open, expiredExcerpt)],
            () async {
              await pickPostsFilter(
                tester,
                current: active,
                next: l10n.postsFilterDrafts,
              );
              final card = _inside(
                find.byType(PostsTabView),
                find.byType(TenturaTechCard),
              );
              expect(card, findsOneWidget);
              expect(
                _inside(card, find.byType(TenturaLifetimePill)),
                findsNothing,
              );
              for (final copy in [
                russian ? ruDraftEyebrow : 'Draft',
                russian ? ruDraftEdited : 'edited 2h ago',
                russian ? ruDraftUntitled : 'Untitled draft',
              ]) {
                visible(_inside(card, text(copy)), copy);
              }
              final continueLabel = russian ? ruDraftContinue : 'Continue';
              visible(
                _inside(card, find.widgetWithText(FilledButton, continueLabel)),
                continueLabel,
              );

              await pickPostsFilter(
                tester,
                current: l10n.postsFilterDrafts,
                next: archive,
              );
              final archived = postRowWith(expiredExcerpt);
              expect(archived, findsOneWidget);
              final tag = russian ? ruArchivedTag : 'Archived';
              final ended = russian ? ruEndedDecember4 : 'ended 4 Dec';
              visible(_inside(archived, text(tag)), tag);
              visible(_inside(archived, text(ended)), ended);
              visible(_inside(archived, view), 'archived: $viewLabel');
            },
          );

          await checkScreen(
            [completed(BeaconStatus.closed, closedExcerpt)],
            () async {
              await pickPostsFilter(tester, current: active, next: archive);
              final closed = postRowWith(closedExcerpt);
              expect(closed, findsOneWidget);
              final marker = russian ? ruClosedMarker : 'closed';
              visible(_inside(closed, text(marker)), marker);
              visible(_inside(closed, view), 'closed: $viewLabel');
            },
          );

          await checkScreen([], () async {
            var current = active;
            final emptyCopy = russian
                ? ruPostsEmpty
                : {
                    PostsFilter.active: (
                      'No active posts',
                      'Share something with your trusted people. Posts last up to 3 days.',
                    ),
                    PostsFilter.authored: ('You have no posts yet', null),
                    PostsFilter.drafts: (
                      'No drafts',
                      'Posts you save without publishing appear here.',
                    ),
                    PostsFilter.archived: (
                      'No archived posts',
                      'Posts appear here when their time ends.',
                    ),
                  };
            for (final MapEntry(key: filter, value: (title, body))
                in emptyCopy.entries) {
              final next = postsFilterLabel(l10n, filter);
              if (next != current)
                await pickPostsFilter(tester, current: current, next: next);
              current = next;
              expect(postsEmptyState, findsOneWidget);
              visible(
                find.descendant(of: postsEmptyState, matching: text(title)),
                title,
              );
              if (body != null)
                visible(
                  find.descendant(of: postsEmptyState, matching: text(body)),
                  body,
                );
            }
          });
          expect(missingCopy, isEmpty);
        },
      );
    }
  });

  group('Post feed card', () {
    testWidgets('shows an author header and ownership without provenance', (
      tester,
    ) async {
      await tester.pumpWidget(postCardHost(_post(isAuthor: true), now: _now));
      expect(find.text('QA Alice'), findsOneWidget);
      expect(find.text('Your post'), findsOneWidget);
      expect(find.textContaining(RegExp(r'\bvia\b|\bto you\b')), findsNothing);

      final avatar = find.byType(TenturaAvatar);
      expect(avatar, findsOneWidget);
      expect(tester.widget<TenturaAvatar>(avatar).profile.id, 'Uauthor000001');
      expect(tester.getSize(avatar), const Size.square(40));
      expect(
        tester.getTopLeft(avatar).dx,
        lessThan(tester.getTopLeft(find.text('QA Alice')).dx),
      );
      expect(
        find.ancestor(of: avatar, matching: find.byType(TenturaTechCard)),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.forum_outlined), findsNothing);
    });

    testWidgets(
      'displays up to two lines of the opening text with ellipsis',
      (
        tester,
      ) async {
        await tester.pumpWidget(postCardHost(_post(), now: _now));
        final body = tester.widget<Text>(find.text(_root));
        expect(body.maxLines, 2);
        expect(body.overflow, TextOverflow.ellipsis);
      },
    );

    testWidgets(
      'the header, body and full-size Open button each open the post once',
      (
        tester,
      ) async {
        var opens = 0;
        await tester.pumpWidget(
          postCardHost(_post(), now: _now, onOpen: () => opens++),
        );
        await tester.tap(find.text(_root).hitTestable());
        await tester.pump();
        expect(opens, 1);

        final header = find.byType(TenturaAvatar).hitTestable();
        expect(header, findsOneWidget);
        await tester.tap(header);
        await tester.pump();
        expect(opens, 2);

        final open = find.widgetWithText(TextButton, 'Open').hitTestable();
        expect(open, findsOneWidget);
        final size = tester.getSize(open);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
        await tester.tap(open);
        await tester.pump();
        expect(opens, 3);
      },
    );

    testWidgets(
      'keeps the Russian lifetime and Open visible at 360 px and 1.3× text',
      (
        tester,
      ) async {
        tester.view.physicalSize = const Size(360, 667);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          postCardHost(
            PostSummary(
              id: 'Bpost00000002',
              authorId: 'Uauthor000002',
              authorName: 'Александра Константинопольская',
              forwardedByName: 'Ярослав',
              rootExcerpt: 'Кто идёт в поход в субботу?',
              lastActivityAt: _now,
              expiresAt: _now.add(const Duration(hours: 18)),
              participantCount: 1,
              unreadCount: 1,
              mutedForever: true,
            ),
            now: _now,
            locale: const Locale('ru'),
            textScale: 1.3,
          ),
        );
        expect(tester.takeException(), isNull);
        final lifetime = find.byType(TenturaLifetimePill);
        expectVisibleOnSurface(tester, lifetime);
        expectVisibleOnSurface(
          tester,
          find.descendant(of: lifetime, matching: find.text('осталось 18 ч')),
        );
        expectVisibleOnSurface(
          tester,
          find.widgetWithText(TextButton, 'Открыть'),
        );
      },
    );
  });
}
