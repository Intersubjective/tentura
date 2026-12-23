import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_viewport_overlay.dart';

Finder get fieldOverlay => find.byType(ConstellationViewportOverlay);

Set<String> fieldKeys(WidgetTester tester, String prefix) => {
  for (final widget in tester.widgetList<Widget>(
    find.descendant(
      of: fieldOverlay,
      matching: find.byWidgetPredicate((w) => w.key is ValueKey<String>),
    ),
  ))
    if (widget.key case ValueKey<String>(
      :final value,
    ) when value.startsWith(prefix))
      value,
};

/// Count actual mounted name plates, not just entries in the placement cache.
/// The frame supplies painted marker bounds (not their larger tap targets).
Set<String> captionKeys(WidgetTester tester) {
  final keys = fieldKeys(tester, 'constellation.label.fp:');
  final frame = tester
      .widget<ConstellationViewportOverlay>(fieldOverlay)
      .frameHolder
      .frame!;
  expect(frame.bodies, isNotEmpty);
  expect(keys, {
    for (final id in frame.labels.keys)
      if (id.startsWith('fp:')) 'constellation.label.$id',
  });
  // Check that every mounted expansion control participates in collision checks.
  expect(fieldKeys(tester, 'constellation.chip.'), {
    for (final author in frame.chips.keys) 'constellation.chip.$author',
  });
  for (final entry in frame.labels.entries) {
    if (!entry.key.startsWith('fp:')) continue;
    final label = entry.value;
    expect(label.isEmpty, isFalse);
    for (final other in [
      ...frame.labels.entries.where((e) => e.key != entry.key),
      ...frame.bodies.entries.where((e) => e.key != entry.key),
      ...frame.chips.entries,
    ]) {
      expect(
        label.overlaps(other.value),
        isFalse,
        reason:
            '${entry.key} caption $label covers ${other.key} ${other.value}',
      );
    }
  }
  return keys;
}

typedef FieldCamera = ({double scale, Offset translation, Size? viewport});

FieldCamera fieldCamera(ConstellationCubit cubit) {
  final graph = cubit.graphController;
  return (
    scale: graph.cameraScale,
    translation: graph.sceneToViewportLocal(Offset.zero),
    viewport: graph.viewportSize,
  );
}

void expectSameCamera(ConstellationCubit cubit, FieldCamera before) {
  final after = fieldCamera(cubit);
  expect(after.viewport, before.viewport);
  expect(after.scale, closeTo(before.scale, 1e-6));
  expect(
    (after.translation - before.translation).distance,
    lessThan(0.01),
    reason: 'Different camera positions: $before and $after',
  );
}

enum FieldZoom { wheel, pinch, controller }

/// Out and back without using any camera reset or second fit.
Future<void> zoomRoundTrip(
  WidgetTester tester,
  ConstellationCubit cubit, {
  FieldZoom input = FieldZoom.controller,
  bool inFirst = false,
}) async {
  final before = fieldCamera(cubit);
  final map = tester.getRect(fieldOverlay);
  final focal = map.center - const Offset(24, 0);
  Future<void> wheel(double delta) async {
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: focal,
        scrollDelta: Offset(0, delta),
      ),
    );
    await tester.pumpAndSettle();
  }

  void checkMoved() {
    expect(
      cubit.graphController.cameraScale,
      inFirst ? greaterThan(before.scale) : lessThan(before.scale),
      reason: '$input must actually zoom the Field',
    );
    captionKeys(tester);
  }

  switch (input) {
    case FieldZoom.pinch:
      // Pinch out (spread) to zoom in first, pinch in to zoom out first.
      const radii = [100.0, 88.0, 80.0, 65.0];
      final path = inFirst ? radii.reversed.toList() : radii;
      final initial = Offset(path.first, 0);
      final left = await tester.startGesture(focal - initial);
      final right = await tester.startGesture(focal + initial);
      Future<void> span(double radius) async {
        await left.moveTo(focal - Offset(radius, 0));
        await right.moveTo(focal + Offset(radius, 0));
        await tester.pump();
      }
      // Establish both pointers at the initial span, then retrace the same
      // two fingers to those positions without correcting the camera.
      for (final radius in path) {
        await span(radius);
      }
      checkMoved();
      for (final radius in path.reversed.skip(1)) {
        await span(radius);
      }
      await left.up();
      await right.up();
    case FieldZoom.wheel:
      await wheel(60);
      checkMoved();
      await wheel(-60);
    case FieldZoom.controller:
      final factor = inFirst ? 1.25 : 0.8;
      cubit.graphController.zoomBy(factor);
      await tester.pumpAndSettle();
      checkMoved();
      cubit.graphController.zoomBy(1 / factor);
  }
  await tester.pumpAndSettle();
  expectSameCamera(cubit, before);
}
