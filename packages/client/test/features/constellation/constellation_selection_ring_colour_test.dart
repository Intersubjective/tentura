import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_node_ring_layer.dart';

import 'fixtures/constellation_reference_fixture.dart';

void main() {
  for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
    testWidgets(
      'selecting a person paints the Field selection-ring color in ${theme.brightness.name}',
      (tester) async {
        final cubit = await loadReferenceCubit();
        addTearDown(cubit.close);
        final field = theme.extension<TenturaFieldColors>()!;
        // Separate selection from primary and the trust-ring roles.
        final selectionColor = theme.colorScheme.error;
        await pumpConstellationBody(
          tester,
          cubit,
          size: const Size(1200, 900),
          theme: theme.copyWith(
            extensions: [
              ...theme.extensions.values.where((e) => e is! TenturaFieldColors),
              field.copyWith(selectionRing: selectionColor),
            ],
          ),
        );
        await tester.pumpAndSettle();
        cubit.graphController.zoomBy(1 / cubit.graphController.cameraScale);
        await tester.pumpAndSettle();

        final rings = find.descendant(
          of: find.byType(ConstellationNodeRingLayer),
          matching: find.byKey(const ValueKey('constellation.nodeRings')),
        );
        List<Color> paintedRingColors() {
          final colors = <Color>[];
          expect(
            tester.renderObject(rings),
            paints..everything((method, arguments) {
              if (method == #drawCircle) {
                final paint = arguments[2] as Paint;
                if (paint.style == PaintingStyle.stroke) {
                  colors.add(paint.color);
                }
              }
              return true;
            }),
          );
          return colors;
        }

        final selectionTone = contains(isSameColorAs(selectionColor));
        expect(paintedRingColors(), isNot(selectionTone));
        cubit.selectPerson('am');
        await tester.pumpAndSettle();
        expect(paintedRingColors(), selectionTone);
      },
    );
  }
}
