import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/ui/widget/basic_chat_body.dart';

/// Check the background layers on the composer's branch, not the fills of
/// controls inside it. Resolve Material defaults as well as checking the
/// physical layers and decorations that actually paint along that branch.
void expectComposerBackground(
  WidgetTester tester, {
  required Element host,
  required Color background,
  bool requireMatchingMaterial = false,
}) {
  final composerFinder = find.byType(BeaconRoomComposer);
  final composer = tester.element(composerFinder);
  if (requireMatchingMaterial) {
    final nearestMaterial = tester.element(
      find.ancestor(of: composerFinder, matching: find.byType(Material)).first,
    );
    final material = nearestMaterial.widget as Material;
    if (material.type != MaterialType.transparency) {
      expect(
        _materialFill(nearestMaterial, material),
        background,
        reason: 'The nearest Material must be transparent or match the card',
      );
    }
  }
  var reachedHost = false;
  composer.visitAncestorElements((ancestor) {
    if (identical(ancestor, host)) {
      reachedHost = true;
      return false;
    }
    final widget = ancestor.widget;
    final color = switch (widget) {
      Material() => _materialFill(ancestor, widget),
      PhysicalModel(:final color) => color,
      PhysicalShape(:final color) => color,
      ColoredBox(:final color) => color,
      DecoratedBox(decoration: BoxDecoration(:final color)) => color,
      DecoratedBox(decoration: ShapeDecoration(:final color)) => color,
      _ => null,
    };
    if (color != null) {
      expect(
        Color.alphaBlend(color, background),
        background,
        reason:
            '${widget.runtimeType} behind the composer must not '
            'change the ${host.widget.runtimeType} background',
      );
    }
    return true;
  });
  expect(
    reachedHost,
    isTrue,
    reason: 'The composer is inside the expected host',
  );
}

Color? _materialFill(Element context, Material material) {
  if (material.type == MaterialType.transparency) return null;
  final theme = Theme.of(context);
  final fill =
      material.color ??
      switch (material.type) {
        MaterialType.canvas => theme.canvasColor,
        MaterialType.card => theme.cardColor,
        _ => null,
      };
  if (fill == null) return null;
  return theme.useMaterial3
      ? ElevationOverlay.applySurfaceTint(
          fill,
          material.surfaceTintColor,
          material.elevation,
        )
      : ElevationOverlay.applyOverlay(context, fill, material.elevation);
}
