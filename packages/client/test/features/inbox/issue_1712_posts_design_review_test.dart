// Design review #1712 — Posts list chrome, footer density and chip cues.
//
// Finding 1: failed first load keeps title, blank summary and filters.
// Finding 2: compact footer reflows Open onto a second row (RU 375×667).
// Finding 6: large Russian text shows a trailing scroll fade on the chip row.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/domain/entity/post_participant_preview.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/ui/widget/post_feed_card.dart';
import 'package:tentura/features/inbox/ui/widget/posts_tab_view.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import 'posts_filter_row_expectations.dart';
import 'posts_tab_wire_test_support.dart';
import 'post_feed_card_test_support.dart';

const _russianFilters = ['Активные', 'Мои', 'Черновики', 'Архив'];

void main() {
  group('Issue 1712 finding 1 — Posts load error chrome', () {
    testWidgets('on a phone keeps title, filters and a blank summary', (
      tester,
    ) async {
      await tester.runAsync(loadBundledBodyFont);
      final wire = PostsTabWire(
        const [],
        myPostsResponse: (_) async => http.Response(
          jsonEncode({
            'errors': [
              {'message': 'network down'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      await withPostsTab(
        tester,
        size: kPhoneSurface,
        locale: const Locale('ru'),
        wire: wire,
        body: (_) async {
          expect(find.text('Посты'), findsOneWidget);
          expect(find.textContaining('0 активн'), findsNothing);
          for (final label in _russianFilters) {
            expect(postsFilterChip(label), findsOneWidget);
          }
          expect(find.byType(ScreenLoadErrorPanel), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    });

    testWidgets('on a wide window keeps the pane title without a false count', (
      tester,
    ) async {
      await tester.runAsync(loadBundledBodyFont);
      final wire = PostsTabWire(
        const [],
        myPostsResponse: (_) async => http.Response(
          jsonEncode({
            'errors': [
              {'message': 'network down'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      await withPostsTab(
        tester,
        size: const Size(1440, 900),
        locale: const Locale('en'),
        wire: wire,
        body: (_) async {
          expect(find.byKey(PostsFilterPane.paneKey), findsOneWidget);
          expect(find.text('Posts'), findsOneWidget);
          expect(find.textContaining('0 active'), findsNothing);
          expect(find.byType(ScreenLoadErrorPanel), findsOneWidget);
        },
      );
    });
  });

  group('Issue 1712 finding 2 — Post card footer on a phone', () {
    testWidgets('RU 375×667 at 1.3× keeps Open on one row under the counts', (
      tester,
    ) async {
      await tester.runAsync(loadBundledBodyFont);
      final post = PostSummary(
        id: 'B1712footer01',
        authorId: 'Upeer',
        authorName: 'Мария',
        lastActivityAt: DateTime.utc(2026, 11, 4),
        participantCount: 2,
        notOpenedCount: 2,
        unreadCount: 1,
        previewParticipants: const [
          PostParticipantPreview(id: 'U1', displayName: 'Борис', avatar: ''),
          PostParticipantPreview(id: 'U2', displayName: 'Вера', avatar: ''),
        ],
      );
      tester.view.physicalSize = kPhoneSurface;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        postCardHost(
          post,
          now: DateTime.utc(2026, 11, 4),
          locale: const Locale('ru'),
          textScale: 1.3,
          onOpen: () {},
        ),
      );
      await tester.pump();
      final l10n = L10n.of(tester.element(find.byType(PostFeedCard)))!;
      final open = find.text(l10n.postCardOpen);
      final counts = find.textContaining('человек', findRichText: true);
      expect(open, findsOneWidget);
      expect(counts, findsOneWidget);
      final openRect = tester.getRect(open);
      final countsRect = tester.getRect(counts);
      expect(openRect.top, greaterThan(countsRect.bottom - 1));
      final card = tester.getRect(find.byType(TenturaTechCard));
      final tt = tester.element(find.byType(PostFeedCard)).tt;
      expect(
        card.right - openRect.right,
        closeTo(tt.cardPadding.horizontal / 2, 1),
      );
      expect(openRect.height, lessThan(44));
      expect(tester.takeException(), isNull);
    });
  });

  group('Issue 1712 finding 6 — filter chip scroll cue', () {
    testWidgets(
      '1.3× Russian shows a trailing fade before the row is dragged',
      (
        tester,
      ) async {
        await tester.runAsync(loadBundledBodyFont);
        await withPostsTab(
          tester,
          size: const Size(375, 667),
          locale: const Locale('ru'),
          textScale: 1.3,
          wire: oneDraftPostsWire(),
          body: (_) async {
            final row = PostsFilterRowProbe(tester, _russianFilters);
            expect(row.horizontal?.maxScrollExtent, greaterThan(0.5));
            row.recordFades('start at 1.3×');
            row.expectRecordedFades();
          },
        );
      },
    );
  });
}
