import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_view/ui/widget/beacon_pinned_fact_card.dart';
import 'package:tentura/ui/widget/tentura_fullscreen_image_viewer.dart';

import '../beacon_threads/support/post_collage_fixture.dart';

void main() {
  testWidgets('a pinned fact previews both photos and opens the one tapped', (
    tester,
  ) async {
    await pumpCollagePinnedFact(tester, collageAttachments(2));

    final card = find.byType(BeaconPinnedFactCard);
    expect(
      find.descendant(of: card, matching: find.byType(PageView)),
      findsNothing,
    );
    for (final icon in [Icons.chevron_left, Icons.chevron_right]) {
      expect(
        find.descendant(of: card, matching: find.byIcon(icon)),
        findsNothing,
      );
    }
    final collage = photoCollageIn(card);
    expect(collage, findsOneWidget);
    final tiles = photoCollageTiles(collage);
    expect(tiles, findsNWidgets(2));
    await tester.tap(tiles.last);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TenturaFullscreenImageViewer>(
            find.byType(TenturaFullscreenImageViewer),
          )
          .initialIndex,
      1,
    );
    expect(find.text('2 / 2'), findsOneWidget);
  });
}
