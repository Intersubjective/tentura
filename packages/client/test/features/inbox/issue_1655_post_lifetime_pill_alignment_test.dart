import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/components/tentura_lifetime.dart';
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
      'Refs #1655: lifetime pill hugs card end at ${size.width} ru',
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
        expect(
          pillRect.right,
          closeTo(cardRect.right - tt.cardPadding.right, 4),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
