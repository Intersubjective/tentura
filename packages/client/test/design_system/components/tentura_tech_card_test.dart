import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import '../support/surface_widget_harness.dart';

const _content = 'Подробности';
const _corners = BorderRadius.all(Radius.circular(24));

void main() {
  group('Tech card surfaces', () {
    for (final (mode, theme) in surfaceThemes) {
      for (final (variant, card) in [
        ('default', const TenturaTechCard(child: Text(_content))),
        (
          'tappable',
          TenturaTechCard(onTap: () {}, child: const Text(_content)),
        ),
      ]) {
        testWidgets(
          '$mode $variant cards have a borderless surface and 16 px padding',
          (tester) async {
            await pumpSurfaceWidget(tester, theme, card);

            final surface = find
                .ancestor(
                  of: find.text(_content),
                  matching: find.descendant(
                    of: find.byType(TenturaTechCard),
                    matching: find.byType(Material),
                  ),
                )
                .first;
            final material = tester.widget<Material>(surface);
            expect(material.color, theme.colorScheme.surfaceContainerLowest);
            expect(
              _paddingAroundContent(tester, surface),
              const EdgeInsets.all(16),
            );
            expect(
              material.shape,
              isA<RoundedRectangleBorder>()
                  .having((shape) => shape.side, 'border side', BorderSide.none)
                  .having(
                    (shape) => shape.borderRadius.resolve(TextDirection.ltr),
                    'corners',
                    _corners,
                  ),
            );
          },
        );
      }

      testWidgets('$mode static cards have a borderless padded card surface', (
        tester,
      ) async {
        await pumpSurfaceWidget(
          tester,
          theme,
          const TenturaTechCardStatic(child: Text(_content)),
        );

        final surface = find.descendant(
          of: find.byType(TenturaTechCardStatic),
          matching: find.byType(DecoratedBox),
        );
        final decoration = tester.widget<DecoratedBox>(surface).decoration;
        expect(
          decoration,
          isA<BoxDecoration>()
              .having(
                (box) => box.color,
                'fill',
                theme.colorScheme.surfaceContainerLowest,
              )
              .having(
                (box) => box.border,
                'border',
                anyOf(isNull, const Border()),
              )
              .having(
                (box) => box.borderRadius?.resolve(TextDirection.ltr),
                'corners',
                _corners,
              ),
        );
        expect(
          _paddingAroundContent(tester, surface),
          const EdgeInsets.all(16),
        );
      });
    }
  });
}

EdgeInsets _paddingAroundContent(WidgetTester tester, Finder surface) {
  final outer = tester.getRect(surface);
  final inner = tester.getRect(find.text(_content));
  return EdgeInsets.fromLTRB(
    inner.left - outer.left,
    inner.top - outer.top,
    outer.right - inner.right,
    outer.bottom - inner.bottom,
  );
}
