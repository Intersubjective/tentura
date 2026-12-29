import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

void main() {
  for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
    test(
      'Without retired capabilities, ${theme.brightness} keeps layout, tag and field extensions',
      () {
        expect(theme.extension<TenturaTokens>(), isNotNull);
        expect(theme.extension<TenturaTagColors>(), isNotNull);
        expect(theme.extension<TenturaFieldColors>(), isNotNull);
        expect(
          theme.extensions.keys.map((type) => type.toString()),
          isNot(contains('TenturaCapabilityColors')),
        );
      },
    );
  }
  group('TenturaTagColors theme composition', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      for (final width in [400.0, 700.0, 1000.0]) {
        final wc = windowClassForWidth(width);
        testWidgets(
          '$brightness × $wc exposes exact personal tag swatches',
          (tester) async {
            final theme = brightness == Brightness.light
                ? TenturaTheme.light()
                : TenturaTheme.dark();
            final expected = brightness == Brightness.light
                ? TenturaTagColors.light
                : TenturaTagColors.dark;

            late TenturaTagColors colors;
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                home: MediaQuery(
                  data: MediaQueryData(size: Size(width, 800)),
                  child: TenturaResponsiveScope(
                    child: Builder(
                      builder: (context) {
                        colors = context.tagColors;
                        return const SizedBox.shrink();
                      },
                    ),
                  ),
                ),
              ),
            );

            expect(colors.swatches, expected.swatches);
            expect(
              Theme.of(
                tester.element(find.byType(SizedBox)),
              ).extension<TenturaTokens>(),
              isNotNull,
            );
          },
        );
      }
    }

    testWidgets('tagColors fails fast when extension is absent', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Builder(
            builder: (context) {
              expect(
                () => context.tagColors,
                throwsA(isA<TypeError>()),
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
    });
  });
}
