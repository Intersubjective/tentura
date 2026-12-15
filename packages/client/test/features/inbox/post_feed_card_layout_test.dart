import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/ui/bloc/posts_cubit.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';
import 'package:tentura/features/inbox/ui/widget/posts_tab_view.dart';
import 'package:tentura/ui/l10n/l10n.dart';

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

void main() {
  var clock = _now;
  setUp(() {
    clock = _now;
    RelativeTimestampTicker.debugClock = () => clock;
  });
  tearDown(() => RelativeTimestampTicker.debugClock = null);

  group('Russian Posts feed layout at enlarged text', () {
    const ru = Locale('ru');
    final l10n = lookupL10n(ru);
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
    const viewports = [
      (kPhoneSurface, Brightness.light),
      (Size(390, 844), Brightness.light),
      (Size(390, 844), Brightness.dark),
      (Size(1440, 900), Brightness.light),
      (Size(1440, 900), Brightness.dark),
    ];
    for (final (size, brightness) in viewports) {
      testWidgets(
        'Russian draft, archived, closed and empty feeds fit at $size in $brightness at 1.3× text',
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
            locale: ru,
            brightness: brightness,
            textScale: 1.3,
            clock: () => now,
            wire: PostsTabWire(rows),
            body: (_) async {
              expect(postsChipRow, findsOneWidget);
              await body();
              expect(tester.takeException(), isNull);
            },
          );
          Finder text(String copy) => find.text(copy, findRichText: true);
          final view = find.widgetWithText(TextButton, ruView);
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
              expect(find.byType(TenturaTechCard), findsOneWidget);
              for (final copy in [
                ruDraftEyebrow,
                ruDraftEdited,
                ruDraftUntitled,
              ]) {
                visible(text(copy), copy);
              }
              visible(
                find.widgetWithText(FilledButton, ruDraftContinue),
                ruDraftContinue,
              );

              await pickPostsFilter(
                tester,
                current: l10n.postsFilterDrafts,
                next: archive,
              );
              expect(postRowWith(expiredExcerpt), findsOneWidget);
              visible(text(ruArchivedTag), ruArchivedTag);
              visible(
                find.textContaining(ruEndedDecember4, findRichText: true),
                ruEndedDecember4,
              );
              visible(view, 'archived: $ruView');
            },
          );

          await checkScreen(
            [completed(BeaconStatus.closed, closedExcerpt)],
            () async {
              await pickPostsFilter(tester, current: active, next: archive);
              expect(postRowWith(closedExcerpt), findsOneWidget);
              visible(text(ruClosedMarker), ruClosedMarker);
              visible(view, 'closed: $ruView');
            },
          );

          await checkScreen([], () async {
            var current = active;
            for (final MapEntry(key: filter, value: (title, body))
                in ruPostsEmpty.entries) {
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
      'displays up to three lines of the opening text with ellipsis',
      (
        tester,
      ) async {
        await tester.pumpWidget(postCardHost(_post(), now: _now));
        final body = tester.widget<Text>(find.text(_root));
        expect(body.maxLines, 3);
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
