import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/phone_surface.dart';
import 'post_feed_card_test_support.dart';

void main() {
  final now = DateTime.utc(2030, 1, 1, 12);
  setUp(() => RelativeTimestampTicker.debugClock = () => now);
  tearDown(() => RelativeTimestampTicker.debugClock = null);

  Future<void> pumpCard(
    WidgetTester tester,
    Duration remaining, {
    Locale locale = const Locale('en'),
  }) => tester.pumpWidget(
    postCardHost(
      PostSummary(
        id: 'Bpost00000001',
        authorId: 'U1',
        authorName: 'Олег',
        rootExcerpt: 'Кто в субботу?',
        lastActivityAt: now,
        expiresAt: now.add(remaining),
      ),
      now: now,
      locale: locale,
    ),
  );

  group('Post feed card lifetime', () {
    for (final sample in [
      (
        description: '18 hours',
        remaining: const Duration(hours: 18),
        short: '18 h left',
        spoken: '18 hours left',
        warn: false,
      ),
      (
        description: 'exactly 3 hours',
        remaining: const Duration(hours: 3),
        short: '3 h left',
        spoken: '3 hours left',
        warn: false,
      ),
      (
        description: '2 days',
        remaining: const Duration(days: 2),
        short: '2 d left',
        spoken: '2 days left',
        warn: false,
      ),
      (
        description: 'just under 3 hours',
        remaining: const Duration(hours: 2, minutes: 59),
        short: '3 h left',
        spoken: '3 hours left',
        warn: true,
      ),
    ]) {
      testWidgets(
        '${sample.description} left has ${sample.warn ? 'warning' : 'neutral'} tone and a full spoken label',
        (
          tester,
        ) async {
          await pumpCard(tester, sample.remaining);
          final pill = find.byType(TenturaLifetimePill);
          expect(pill, findsOneWidget);
          final label = find.descendant(
            of: pill,
            matching: find.text(sample.short),
          );
          expect(label, findsOneWidget);
          expect(find.textContaining('⏳', findRichText: true), findsNothing);

          final tt = tester.element(pill).tt;
          expect(
            tester.widget<Text>(label).style?.color,
            sample.warn ? tt.warn : tt.textMuted,
          );
          expect(
            find.bySemanticsLabel(RegExp('\\b${sample.spoken}\\b')),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel(RegExp('⏳|${RegExp.escape(sample.short)}')),
            findsNothing,
          );
        },
      );
    }

    testWidgets(
      'keeps Russian provenance and lifetime text apart at phone width',
      (tester) async {
        await usePhoneSurface(tester);
        await pumpCard(
          tester,
          const Duration(days: 2),
          locale: const Locale('ru'),
        );
        expect(tester.takeException(), isNull);
        final pill = find.byType(TenturaLifetimePill);
        final provenance = find.textContaining('вам', findRichText: true);
        expectVisibleOnSurface(tester, pill);
        expect(provenance, findsOneWidget);
        expect(
          tester.getRect(pill).overlaps(tester.getRect(provenance)),
          isFalse,
        );
        expect(
          find.textContaining('осталось', findRichText: true),
          findsOneWidget,
        );
        expect(find.textContaining('⏳', findRichText: true), findsNothing);
      },
    );
  });
}
