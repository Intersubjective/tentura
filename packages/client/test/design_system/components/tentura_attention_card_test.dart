import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import '../support/surface_widget_harness.dart';

void main() {
  for (final (mode, theme) in surfaceThemes) {
    testWidgets(
      '$mode attention card paints the attention container fill',
      (
        tester,
      ) async {
        const label = 'Нужно решение';
        await pumpSurfaceWidget(
          tester,
          theme,
          TenturaTechCard.attention(child: const Text(label)),
        );

        final text = find.text(label);
        final surface = find
            .ancestor(
              of: text,
              matching: find.descendant(
                of: find.byType(TenturaTechCard),
                matching: find.byType(Material),
              ),
            )
            .first;
        final material = tester.widget<Material>(surface);
        final tokens = theme.extension<TenturaTokens>()!;
        expect(material.color, tokens.attentionContainer);
      },
    );
  }
}
