import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/util/layout_geometry_adapters.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_geometry.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';

import 'constellation_arrange_harness.dart';
import 'constellation_field_test_harness.dart';
import 'constellation_layout_history_harness.dart';
import 'constellation_reference_fixture.dart';
import 'shape_preview.dart';

typedef ShapeWire = ({
  LayoutHistoryServer server,
  LayoutHistoryHarness h,
  ConstellationSelectionCubit selection,
});

/// The Field over the wire, with a sector preview opened from the bar.
Future<ShapeWire> openShapePreview(
  WidgetTester tester, {
  LayoutHistoryServer? field,
  List<ConstellationAnchorTarget>? selected,
  String language = 'en',
}) async {
  final server = field ?? LayoutHistoryServer();
  final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
  await pumpConstellationBody(
    tester,
    h.cubit,
    size: language == 'ru' ? const Size(375, 667) : const Size(1200, 900),
    locale: Locale(language),
  );
  await tester.pumpAndSettle();
  final selection = tester.constellationSelectionUnderTest();
  enterConstellationArrangingForTests(selection);
  selection.addAll(selected ?? [arrangePersonOne, arrangePersonTwo]);
  await tester.pumpAndSettle();
  final arrange = find.byKey(const Key('constellation.selection.arrange'));
  await tester.ensureVisible(arrange);
  await tester.pumpAndSettle();
  expect(selection.state.count, selected?.length ?? 2);
  expect(
    tester.widget<FilledButton>(arrange).enabled,
    isTrue,
    reason: 'Arrange counts only placeable targets',
  );
  if (selected != null) {
    for (final t in selected) {
      drawnNode(h.cubit, t);
    }
  }
  await tester.tap(arrange);
  await tester.pumpAndSettle();
  expect(selection.state.sector, isNotNull, reason: 'the preview is open');
  return (server: server, h: h, selection: selection);
}

// Ferry crosses the real HTTP client zone. Pump frames as well as that zone;
// pumpAndSettle alone can finish before the first response (or wait forever
// on a saving spinner).
Future<void> pumpShapeWire(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> applyShape(WidgetTester tester) async {
  await tester.ensureVisible(shapeApply);
  await tester.pumpAndSettle();
  await tester.tap(shapeApply);
  await pumpShapeWire(tester);
}

Completer<void> shapeResponseGate() {
  final gate = Completer<void>();
  addTearDown(() {
    if (!gate.isCompleted) gate.complete();
  });
  return gate;
}

void expectShapePosition(Map<String, dynamic> op, Offset ghost) {
  final expected = constellationPointToV1Anchor(ghost.lPoint);
  // Undo the viewport transform to floating point precision, not a
  // pixel-sized tolerance (which would mask an extra clamp).
  expect(op['position'], {
    'xUnits': closeTo(expected.xUnits, 1e-10),
    'yUnits': closeTo(expected.yUnits, 1e-10),
    'coordinateSpaceVersion': expected.coordinateSpaceVersion,
  }, reason: '${op['targetId']} must be sent exactly as drawn');
}

void expectShapeOps(
  LayoutHistoryServer server,
  Map<ConstellationAnchorTarget, Offset> ghosts,
) {
  final ops = server.batches.expand((b) => b);
  expect(
    ops.map((op) => op['targetId']),
    unorderedEquals(ghosts.keys.map((t) => t.id)),
  );
  for (final e in ghosts.entries) {
    final op = ops.singleWhere((o) => o['targetId'] == e.key.id);
    expect(
      op['targetKind'],
      e.key.kind == ConstellationAnchorTargetKind.person ? 'PERSON' : 'BEACON',
    );
    expectShapePosition(op, e.value);
  }
}

ConstellationAnchorTarget pinShapeRequest(
  LayoutHistoryServer server,
  int i, {
  bool locked = false,
}) {
  final target = ConstellationAnchorTarget.beacon('r$i');
  server.requests.add(
    ConstellationRequest(
      id: target.id,
      authorId: locked ? 'ego' : 'p$i',
      title: 'Request $i',
      status: 0,
      pinState: locked ? 'noAccess' : null,
    ),
  );
  server.anchors[target] = arrangePosition(
    -1 + (i % 16) * 1.0,
    5 + (i ~/ 16) * 1.0,
  );
  return target;
}

void aimShapeLeft(ConstellationSelectionCubit selection) {
  selection.editSector(
    selection.state.sector!.copyWith(
      centre: (x: shapeLeftEdge, y: kConstellationCanvasCentre),
      direction: math.pi,
    ),
  );
}

const shapeLeftEdge =
    kConstellationCanvasCentre +
    kConstellationCoordinateMinUnits * kConstellationRingUnitPixels +
    1;
