import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import '../support/typography_expectations.dart';

void main() {
  const color = Color(0xff426389);

  test(
    'Roboto Flex typography marks the legacy label aliases deprecated',
    () async {
      final path = File('lib/design_system/tentura_text.dart').absolute.path;
      final flutterRoot = Platform.environment['FLUTTER_ROOT'];
      final contexts = AnalysisContextCollection(
        includedPaths: [path],
        sdkPath: flutterRoot == null ? null : '$flutterRoot/bin/cache/dart-sdk',
      );
      addTearDown(contexts.dispose);
      final result = await contexts
          .contextFor(path)
          .currentSession
          .getLibraryByUri(
            'package:tentura/design_system/tentura_text.dart',
          );
      expect(result, isA<LibraryElementResult>());
      final text = (result as LibraryElementResult).element.getClass(
        'TenturaText',
      );
      expect(text, isNotNull);
      expect(
        {
          for (final alias in ['typeLabel', 'navLabel'])
            alias: text!.getMethod(alias)?.metadata.hasDeprecated,
        },
        {'typeLabel': true, 'navLabel': true},
      );
    },
  );

  for (final (name, style, size, lineHeight, weight, tracking) in [
    ('body', TenturaText.body, 16.0, 24.0, 400, null),
    ('command', TenturaText.command, 14.0, 20.0, 600, null),
    ('status', TenturaText.status, 14.0, 20.0, 400, null),
    // The compatibility aliases must keep their role metrics.
    // ignore: deprecated_member_use_from_same_package
    ('typeLabel', TenturaText.typeLabel, 12.0, 16.0, 650, 0.5),
    // The compatibility aliases must keep their role metrics.
    // ignore: deprecated_member_use_from_same_package
    ('navLabel', TenturaText.navLabel, 12.0, 16.0, 600, null),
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

  test('Roboto Flex typography keeps navLabel equivalent to labelMedium', () {
    // Exercise the compatibility alias while existing callers may still use it.
    // ignore: deprecated_member_use_from_same_package
    final navLabel = TenturaText.navLabel(color);
    expect(navLabel, TenturaText.labelMedium(color));
  });
}
