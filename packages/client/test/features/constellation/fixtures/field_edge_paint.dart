import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';

import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';

/// Records a scene edge's stroke RGB independently of its fade animation.
int fieldEdgeStrokeRgb(
  WidgetTester tester,
  ConstellationCubit cubit,
  String edgeId,
) {
  final view = tester.widget<GraphView<dynamic, dynamic>>(
    find.byWidgetPredicate((w) => w is GraphView),
  );
  final painter = view.edgePainter as ConstellationEdgePainter;
  final edge = cubit.graphController.edges.singleWhere(
    (edge) => edge.semanticId == edgeId,
  );
  final snapshot = cubit.graphController.renderSnapshot;
  Offset position(String id) {
    final point = snapshot.resolvePosition(id)!;
    return Offset(point.x, point.y);
  }

  final canvas = TestRecordingCanvas();
  painter.paint(
    canvas,
    edge,
    position(edge.source.graphNodeId),
    position(edge.destination.graphNodeId),
  );
  final strokes = [
    for (final entry in canvas.invocations)
      if (entry.invocation.memberName == #drawLine ||
          entry.invocation.memberName == #drawPath)
        if (entry.invocation.positionalArguments.last case final Paint paint
            when paint.style == PaintingStyle.stroke)
          paint.color.toARGB32() & 0x00FFFFFF,
  ];
  expect(strokes, isNotEmpty, reason: 'The Field draws $edgeId');
  return strokes.first;
}
