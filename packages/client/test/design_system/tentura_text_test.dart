import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import '../support/typography_expectations.dart';

void main() {
  const color = Color(0xff426389);

  test('eyebrow and medium label keep their metrics and supplied color', () {
    final eyebrow = TenturaText.eyebrow(color);
    final label = TenturaText.labelMedium(color);

    expectRobotoFlexStyle(
      eyebrow,
      size: 12,
      lineHeight: 16,
      weight: 650,
      letterSpacing: 0.5,
      color: color,
    );
    expect(eyebrow.fontWeight, const FontWeight(650));
    expectRobotoFlexStyle(
      label,
      size: 12,
      lineHeight: 16,
      weight: 600,
      color: color,
    );
    expect(label.fontWeight, FontWeight.w600);
  });

  for (final (name, style, size, lineHeight, weight) in [
    ('body', TenturaText.body, 16.0, 24.0, 400),
    ('command', TenturaText.command, 14.0, 20.0, 600),
    ('status', TenturaText.status, 14.0, 20.0, 400),
  ]) {
    test(
      'Roboto Flex typography gives $name its role metrics and supplied color',
      () {
        expectRobotoFlexStyle(
          style(color),
          size: size,
          lineHeight: lineHeight,
          weight: weight,
          color: color,
        );
      },
    );
  }

  for (final (name, buildStyle) in [
    ('title', TenturaText.title),
    ('bodySmall', TenturaText.bodySmall),
    ('hudBodySmall', TenturaText.hudBodySmall),
    ('tabLabel', TenturaText.tabLabel),
  ]) {
    test(
      'Roboto Flex typography gives $name the variable font at its selected weight',
      () {
        final style = buildStyle(color);
        final weight = style.fontWeight?.value;
        expect(weight, isNotNull);
        expect(style, robotoFlexTypeface(weight!));
      },
    );
  }

  for (final (name, buildStyle, weight) in [
    ('displayLarge', TenturaText.displayLarge, 400),
    ('displayMedium', TenturaText.displayMedium, 400),
    ('displaySmall', TenturaText.displaySmall, 700),
    ('headlineLarge', TenturaText.headlineLarge, 650),
    ('headlineMedium', TenturaText.headlineMedium, 650),
    ('headlineSmall', TenturaText.headlineSmall, 650),
    ('titleLarge', TenturaText.titleLarge, 650),
    ('titleSmall', TenturaText.titleSmall, 600),
    ('bodyLarge', TenturaText.bodyLarge, 400),
    ('bodyMedium', TenturaText.bodyMedium, 400),
    ('labelLarge', TenturaText.labelLarge, 600),
    ('labelMedium', TenturaText.labelMedium, 600),
    ('labelSmall', TenturaText.labelSmall, 650),
  ]) {
    test(
      'Roboto Flex typography applies the specified font axes in $name',
      () => expect(buildStyle(color), robotoFlexTypeface(weight)),
    );
  }

  test(
    'Roboto Flex typography keeps the variable font when enabling tabular figures',
    () {
      final style = TenturaText.withTabular(TenturaText.body(color));
      expect(style, robotoFlexTypeface(400));
      expect(style.fontFeatures, contains(const FontFeature.tabularFigures()));
    },
  );
}
