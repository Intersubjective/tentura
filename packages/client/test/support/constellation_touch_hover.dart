import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Simulate a touch hover over the regions actually hit at [position].
/// The VM MouseTracker filters touch before synthesizing enter, so explicitly
/// deliver that notification too, at the same boundary as MouseTracker.
Future<void> dispatchConstellationTouchHover(
  WidgetTester tester,
  Offset position,
) async {
  final hover = PointerHoverEvent(
    viewId: tester.view.viewId,
    kind: PointerDeviceKind.touch,
    position: position,
    synthesized: true,
  );
  await tester.sendEventToBinding(hover);
  final enter = PointerEnterEvent.fromMouseEvent(hover);
  for (final entry in tester.hitTestOnBinding(position).path) {
    if (entry.target case final RenderMouseRegion region) {
      region.onEnter?.call(enter.transformed(entry.transform));
    }
  }
}
