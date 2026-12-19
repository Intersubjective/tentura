import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderCustomPaint;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/util/constellation_graph_scene.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

/// The preview joins each node to its ghost. Read those lines, not the
/// arrangement algorithm, so the oracle includes the final painted geometry.
List<(Offset, Offset)> paintedShapeLines(WidgetTester tester) {
  final shape = tester.renderObject<RenderCustomPaint>(
    find.byKey(const Key('constellation.sector.shape')),
  );
  final canvas = TestRecordingCanvas();
  shape.paint(TestRecordingPaintingContext(canvas), Offset.zero);
  // The sector also paints two radial guides. Only a ghost connector
  // terminates at the centre of a painted node circle.
  final centres = {
    for (final call in canvas.invocations)
      if (call.invocation.memberName == #drawCircle)
        call.invocation.positionalArguments.first as Offset,
  };
  return [
    for (final call in canvas.invocations)
      if (call.invocation.memberName == #drawLine &&
          centres.contains(call.invocation.positionalArguments[1]))
        (
          call.invocation.positionalArguments[0] as Offset,
          call.invocation.positionalArguments[1] as Offset,
        ),
  ];
}

Offset drawnNode(ConstellationCubit cubit, ConstellationAnchorTarget target) {
  final point = cubit.graphController.renderSnapshot.resolvePosition(
    constellationGraphNodeIdForTarget(target),
  );
  expect(point, isNotNull, reason: '${target.id} is on the Field');
  return Offset(point!.x, point.y);
}

Map<ConstellationAnchorTarget, Offset> paintedShapeTargets(
  WidgetTester tester,
  ConstellationCubit cubit,
  Iterable<ConstellationAnchorTarget> targets,
) {
  final controller = cubit.graphController;
  final lines = paintedShapeLines(tester);
  return {
    for (final target in targets)
      target: () {
        final from = controller.sceneToViewportLocal(drawnNode(cubit, target));
        final joined = lines.where((line) => (line.$1 - from).distance < 1e-4);
        expect(joined, hasLength(1), reason: '${target.id} has one ghost');
        return controller.viewportLocalToScene(joined.single.$2);
      }(),
  };
}

final shapeApply = find.byKey(
  const Key('constellation.selection.sector_apply'),
);

Future<void> focusShapeApply(WidgetTester tester) async {
  bool focused() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    final button = shapeApply.evaluate().single;
    var inside = context == button;
    context.visitAncestorElements((element) {
      if (element == button) inside = true;
      return !inside;
    });
    return inside;
  }

  for (var i = 0; i < 80 && !focused(); i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  expect(focused(), isTrue, reason: 'Tab reaches Apply');
}
