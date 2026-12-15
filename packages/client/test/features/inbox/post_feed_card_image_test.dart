import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'post_feed_card_test_support.dart';

void main() {
  Future<void> pumpRow(
    WidgetTester tester, {
    String? rootImageUrl,
    VoidCallback? onOpen,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: TenturaResponsiveScope(
            child: postCardList(
              PostSummary(
                id: 'P1',
                authorId: 'U1',
                authorName: 'Anna',
                rootImageUrl: rootImageUrl,
                rootExcerpt: 'Root message',
                lastActivityAt: DateTime.utc(2030),
              ),
              now: DateTime.utc(2030),
              onOpen: onOpen ?? () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('Post feed card crops root artwork to 16:9 and keeps the text', (
    tester,
  ) async {
    await pumpRow(tester, rootImageUrl: 'https://example.test/root.jpg');
    final photo = find.byType(TenturaPhoto);
    expect(photo, findsOneWidget);
    final image = tester.widget<Image>(
      find.descendant(of: photo, matching: find.byType(Image)),
    );
    final provider = image.image;
    final network =
        (provider is ResizeImage ? provider.imageProvider : provider)
            as NetworkImage;
    expect(network.url, 'https://example.test/root.jpg');
    expect(image.fit, BoxFit.cover);
    expect(tester.getSize(photo).aspectRatio, closeTo(16 / 9, 0.01));
    expect(find.text('Root message'), findsOneWidget);
    // There is no separate Image+ClipRRect path parallel to TenturaPhoto.
    expect(find.byType(Image), findsOneWidget);
    // The test HTTP client rejects network images. A failed photo must not
    // throw or resurrect the old conversation placeholder.
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.forum_outlined), findsNothing);
  });

  testWidgets('Post feed card omits empty media and still opens', (
    tester,
  ) async {
    var opened = false;
    await pumpRow(tester, onOpen: () => opened = true);
    expect(find.byType(Image), findsNothing);
    expect(find.byType(TenturaPhoto), findsNothing);
    await tester.tap(find.text('Root message'));
    expect(opened, isTrue);
    expect(find.byIcon(Icons.forum_outlined), findsNothing);
  });
}
