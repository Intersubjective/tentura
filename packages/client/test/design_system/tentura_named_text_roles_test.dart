import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import '../support/typography_expectations.dart';

void main() {
  const color = Color(0xff426389);

  for (final (width, windowClass, pageSize, pageLine, detailSize, detailLine)
      in const [
        (375.0, WindowClass.compact, 36.0, 40.0, 28.0, 34.0),
        (720.0, WindowClass.regular, 44.0, 48.0, 36.0, 42.0),
        (1024.0, WindowClass.expanded, 44.0, 48.0, 36.0, 42.0),
      ]) {
    testWidgets(
      'Roboto Flex typography matches page and detail titles to the theme at ${windowClass.name} width',
      (tester) async {
        late BuildContext sample;
        await tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            home: MediaQuery(
              data: MediaQueryData(size: Size(width, 667)),
              child: TenturaResponsiveScope(
                child: Builder(
                  builder: (context) {
                    sample = context;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
        );

        expect(sample.windowClass, windowClass);
        final page = TenturaText.pageTitle(sample);
        final detail = TenturaText.detailTitle(sample);
        expectRobotoFlexStyle(
          page,
          size: pageSize,
          lineHeight: pageLine,
          weight: 700,
        );
        expectRobotoFlexStyle(
          detail,
          size: detailSize,
          lineHeight: detailLine,
          weight: 650,
        );

        final theme = Theme.of(sample).textTheme;
        expect(theme.displaySmall?.fontSize, page.fontSize);
        expect(theme.displaySmall?.height, closeTo(page.height!, 0.001));
        expect(theme.headlineSmall?.fontSize, detail.fontSize);
        expect(theme.headlineSmall?.height, closeTo(detail.height!, 0.001));
      },
    );
  }

  for (final (name, style, size, lineHeight, weight, tracking) in [
    ('sectionTitle', TenturaText.sectionTitle, 20.0, 26.0, 650, null),
    ('cardTitle', TenturaText.cardTitle, 18.0, 24.0, 600, null),
    ('meta', TenturaText.meta, 14.0, 20.0, 400, null),
    ('eyebrow', TenturaText.eyebrow, 12.0, 16.0, 650, 0.5),
  ]) {
    test(
      'Roboto Flex typography gives $name its role metrics and supplied color',
      () {
        expectRobotoFlexStyle(
          style(color),
          size: size,
          lineHeight: lineHeight,
          weight: weight,
          letterSpacing: tracking,
          color: color,
        );
      },
    );
  }

  test('Roboto Flex typography keeps typeLabel equivalent to eyebrow', () {
    // Exercise the compatibility alias while existing callers may still use it.
    // ignore: deprecated_member_use_from_same_package
    final typeLabel = TenturaText.typeLabel(color);
    expect(typeLabel, TenturaText.eyebrow(color));
  });
}
