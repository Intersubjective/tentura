import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/components/tentura_vertical_resize_handle.dart';
import 'package:tentura/features/beacon_threads/ui/widget/thread_detail.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_room_surface.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import 'beacon_view_screen_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(resetBeaconSplitNowPaneWidth);
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets(
    'the handle tracks every drag delta and preserves both pane minimums',
    (
      tester,
    ) async {
      await pumpBeaconViewHarness(
        tester,
        size: const Size(1440, 900),
        beaconState: beaconViewHarnessAuthorState(),
        threadsState: beaconViewHarnessThreadsState(),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ThreadDetail), findsOneWidget);
      final handle = find.byType(TenturaVerticalResizeHandle);
      final discussion = find.byType(BeaconRoomSurface);
      final detail = find.byType(PaneScaffoldMessenger);
      final before = tester.getCenter(handle).dx;
      final discussionBefore = tester.getSize(discussion).width;
      final detailBefore = tester.getSize(detail).width;

      Future<void> dragInBursts(double dx) async {
        final gesture = await tester.startGesture(tester.getCenter(handle));
        // Several pointer moves land between frames on a slow debug web build.
        for (var frame = 0; frame < 4; frame++) {
          for (var i = 0; i < 5; i++) {
            await gesture.moveBy(Offset(dx, 0));
          }
          await tester.pump();
        }
        await gesture.up();
        await tester.pumpAndSettle();
      }

      await dragInBursts(5);
      expect(tester.getCenter(handle).dx, closeTo(before + 100, 2));
      expect(
        tester.getSize(discussion).width,
        closeTo(discussionBefore + 100, 2),
      );
      expect(tester.getSize(detail).width, closeTo(detailBefore - 100, 2));

      await dragInBursts(-5);
      expect(tester.getCenter(handle).dx, closeTo(before, 2));
      expect(tester.getSize(discussion).width, closeTo(discussionBefore, 2));
      expect(tester.getSize(detail).width, closeTo(detailBefore, 2));

      await tester.drag(handle, const Offset(-800, 0));
      await tester.pumpAndSettle();
      expect(tester.getSize(discussion).width, closeTo(360, 0.01));

      await tester.drag(handle, const Offset(800, 0));
      await tester.pumpAndSettle();
      expect(tester.getSize(detail).width, closeTo(560, 0.01));
      expect(tester.takeException(), isNull);
    },
  );
}
