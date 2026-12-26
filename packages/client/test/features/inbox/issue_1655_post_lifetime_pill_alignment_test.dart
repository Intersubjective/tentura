import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/ui/widget/post_feed_card.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/phone_surface.dart';
import 'post_feed_card_test_support.dart';

final _now = DateTime.utc(2030, 6, 1, 12);

void main() {
  setUp(() {
    RelativeTimestampTicker.debugClock = () => _now;
  });
  tearDown(() => RelativeTimestampTicker.debugClock = null);

  for (final size in [kPhoneSurface, const Size(1440, 900)]) {
    testWidgets(
      'the lifetime shares one line with the time at ${size.width} ru',
      (tester) async {
        if (size == kPhoneSurface) {
          await usePhoneSurface(tester);
        } else {
          tester.view
            ..physicalSize = size
            ..devicePixelRatio = 1;
          addTearDown(tester.view.reset);
        }
        final post = PostSummary(
          id: 'Bpost00000099',
          authorId: 'U1',
          authorName: 'Фатима Аль-Мансур',
          rootExcerpt: 'Прогулка',
          lastActivityAt: _now,
          expiresAt: _now.add(const Duration(days: 3)),
        );
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(size: size),
            child: postCardHost(post, now: _now, locale: const Locale('ru')),
          ),
        );
        await tester.pumpAndSettle();
        final card = find.byType(PostFeedCard);
        final pill = find.byType(TenturaLifetimePill);
        expect(pill, findsOneWidget);
        final cardRect = tester.getRect(card);
        final pillRect = tester.getRect(pill);
        final tt = tester.element(card).tt;
        final attribution = tester.getRect(find.text('вам'));
        expect(pillRect.center.dy, closeTo(attribution.center.dy, 1));
        expect(pillRect.left, greaterThan(attribution.right));
        expect(
          pillRect.right,
          lessThanOrEqualTo(cardRect.right - tt.cardPadding.right),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
