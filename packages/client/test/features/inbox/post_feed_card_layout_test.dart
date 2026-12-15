import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import 'post_feed_card_test_support.dart';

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
  setUp(() => RelativeTimestampTicker.debugClock = () => _now);
  tearDown(() => RelativeTimestampTicker.debugClock = null);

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
