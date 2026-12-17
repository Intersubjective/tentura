import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_viewport_overlay.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';

Map<String, Offset> fieldWorldPositions(ConstellationCubit cubit) {
  final snapshot = cubit.graphController.renderSnapshot;
  return {
    for (final id in snapshot.topology.nodesById.keys)
      id: Offset(
        snapshot.resolvePosition(id)!.x,
        snapshot.resolvePosition(id)!.y,
      ),
  };
}

/// The label widgets and overflow targets paint in viewport pixels, not
/// scene units. Check their actual boxes rather than estimating from zoom.
List<String> fieldFitViolations(
  WidgetController tester,
  ConstellationCubit cubit,
  List<String> authors, {
  bool longNames = false,
  bool grouped = true,
}) {
  final viewport = find.byType(ConstellationViewportOverlay);
  final origin = tester.getTopLeft(viewport);
  final safe = cubit
      .fieldCameraViewportInsets(
        tester.element(viewport),
        contextPanelVisible: false,
      )
      .deflateRect(Offset.zero & tester.getSize(viewport));
  final graph = cubit.graphController;
  final frame = tester
      .widget<ConstellationViewportOverlay>(viewport)
      .frameHolder
      .frame!;
  // The reloaded browser document uses LiveWidgetController and reports
  // failures to the driver, which owns the test zone and its expectations.
  final failures = <String>[];
  if (frame.cameraRevision != graph.cameraRevision.value) {
    failures.add('The rendered frame predates the camera change');
  }
  void check(String id, Rect? bounds) {
    if (bounds == null ||
        bounds.isEmpty ||
        !safe.inflate(0.01).contains(bounds.topLeft) ||
        !safe.inflate(0.01).contains(bounds.bottomRight)) {
      failures.add('$id: $bounds outside $safe');
    }
  }

  Rect? rendered(String key) {
    final widget = find.byKey(Key(key));
    return widget.evaluate().isEmpty
        ? null
        : tester.getRect(widget).shift(-origin);
  }

  final people = <String>[];
  var satellites = 0;
  for (final entry in graph.renderSnapshot.topology.nodesById.entries) {
    final node = entry.value.payload;
    if (node is FieldPersonNode) people.add(node.id);
    if (node is FieldBeaconNode) {
      satellites++;
      check(entry.key, frame.bodies[entry.key]);
      final plate = rendered('constellation.label.${entry.key}');
      if (plate != null) check('satellite label ${entry.key}', plate);
    }
  }
  if (grouped && satellites < authors.length) {
    failures.add('Only $satellites satellites for ${authors.length} authors');
  }
  people.sort(
    (a, b) => frame.bodies['fp:$a']!.center.dx.compareTo(
      frame.bodies['fp:$b']!.center.dx,
    ),
  );
  if (people.first != authors.first || people.last != authors.last) {
    failures.add(
      'Expected edge authors $authors, got $people from left to right',
    );
  }
  for (final id in authors) {
    final body = frame.bodies['fp:$id']!;
    check('body $id', body);
    final label = rendered('constellation.label.fp:$id');
    if (longNames && label != null && label.width <= body.width) {
      failures.add(
        'Expected a plate wider than the body for $id: $label vs $body',
      );
    }
    check('name $id', label);
    if (!grouped) continue;
    if ((cubit.overflowHiddenCountByAuthor[id] ?? 0) <= 0 ||
        cubit.isSatelliteOverflowExpanded(id)) {
      failures.add('Expected a collapsed Request group for $id');
    }
    check('overflow $id', rendered('constellation.chip.$id'));
  }
  return failures;
}
