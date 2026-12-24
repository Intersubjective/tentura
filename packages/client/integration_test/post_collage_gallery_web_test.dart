import 'package:blurhash_shader/blurhash_shader.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_pinned_fact_card.dart';
import 'package:tentura/ui/widget/tentura_fullscreen_image_viewer.dart';

import '../test/features/beacon_threads/support/post_collage_fixture.dart';

Finder get _collage => photoCollageIn(find.byType(PostRootPinCard));

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(BlurHash.loadShader);
  testWidgets('the overflow tile announces and opens the first hidden photo', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      await pumpPostCollageRoot(tester, 5, blurHash: collageBlurHash);
      final more = find.text('+2');
      final announcement = find.bySemanticsLabel('2 more photos');
      expect(more, findsOneWidget);
      expect(announcement, findsOneWidget);
      expect(tester.getSemantics(announcement).label, '2 more photos');
      expect(
        tester.getRect(announcement).contains(tester.getCenter(more)),
        isTrue,
      );

      await tester.tap(more);
      await tester.pumpAndSettle();
      final viewer = find.byType(TenturaFullscreenImageViewer);
      expect(
        tester.widget<TenturaFullscreenImageViewer>(viewer).initialIndex,
        3,
      );
      expect(find.text('4 / 5'), findsOneWidget);
    } finally {
      semantics.dispose();
    }
  });

  for (final index in [0, 1, 2]) {
    testWidgets('Post preview ${index + 1} opens its own full-screen photo', (
      tester,
    ) async {
      await pumpPostCollageRoot(tester, 3, blurHash: collageBlurHash);
      final tiles = photoCollageTiles(_collage);
      expect(tiles, findsNWidgets(3));
      await tester.tap(tiles.at(index));
      await tester.pumpAndSettle();
      final viewer = find.byType(TenturaFullscreenImageViewer);
      expect(
        tester.widget<TenturaFullscreenImageViewer>(viewer).initialIndex,
        index,
      );
      expect(find.text('${index + 1} / 3'), findsOneWidget);
    });
  }

  for (final (label, surface, mount, tapDelay) in [
    ('reply', RoomMessageTile, pumpCollageReply, kDoubleTapTimeout),
    ('pinned fact', BeaconPinnedFactCard, pumpCollagePinnedFact, Duration.zero),
  ]) {
    testWidgets('the second $label photo opens at its own position in Chrome', (
      tester,
    ) async {
      await mount(tester, collageAttachments(2));
      final tiles = photoCollageTiles(photoCollageIn(find.byType(surface)));
      expect(tiles, findsNWidgets(2));
      await tester.tap(tiles.last);
      await tester.pump(tapDelay);
      await tester.pumpAndSettle();
      final viewer = tester.widget<TenturaFullscreenImageViewer>(
        find.byType(TenturaFullscreenImageViewer),
      );
      expect(viewer.initialIndex, 1);
      expect(find.text('2 / 2'), findsOneWidget);
    });
  }
}
