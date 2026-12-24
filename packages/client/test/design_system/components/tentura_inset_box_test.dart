import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import '../support/surface_widget_harness.dart';

void main() {
  const content = Text('Заметка');
  for (final (mode, theme) in surfaceThemes) {
    final tokens = theme.extension<TenturaTokens>()!;
    final noBorder = anyOf(isNull, const Border());
    for (final (variant, box, fill, border) in [
      (
        'default',
        TenturaInsetBox(child: content),
        theme.colorScheme.surfaceContainerHigh,
        noBorder,
      ),
      (
        'attention',
        TenturaInsetBox.attention(child: content),
        tokens.attentionInset,
        theme.brightness == Brightness.dark
            ? equals(Border.all(color: tokens.attentionInsetBorder, width: 1))
            : noBorder,
      ),
    ]) {
      testWidgets('$mode $variant inset paints a 16 px rounded surface', (
        tester,
      ) async {
        await pumpSurfaceWidget(tester, theme, box);

        final surface = find
            .ancestor(
              of: find.text(content.data!),
              matching: find.descendant(
                of: find.byType(TenturaInsetBox),
                matching: find.byType(DecoratedBox),
              ),
            )
            .first;
        final decoration = tester.widget<DecoratedBox>(surface).decoration;
        expect(
          decoration,
          isA<BoxDecoration>()
              .having((box) => box.color, 'fill', fill)
              .having(
                (box) => box.borderRadius?.resolve(TextDirection.ltr),
                'corners',
                const BorderRadius.all(Radius.circular(16)),
              )
              .having((box) => box.border, 'border', border),
          reason: 'The inset must paint around its child',
        );
      });
    }
  }
}
