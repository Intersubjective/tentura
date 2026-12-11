import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

Future<Map<String, List<String>>> readBundledFonts() async {
  final entries =
      jsonDecode(await rootBundle.loadString('FontManifest.json'))
          as List<dynamic>;
  return {
    for (final entry in entries.cast<Map<String, dynamic>>())
      entry['family'] as String: [
        for (final font
            in (entry['fonts'] as List<dynamic>).cast<Map<String, dynamic>>())
          font['asset'] as String,
      ],
  };
}

Future<void> loadBundledBodyFont() async {
  final family = TenturaTheme.light().textTheme.bodyMedium!.fontFamily!;
  final assets = (await readBundledFonts())[family];
  expect(assets, isNotEmpty, reason: 'Missing bundled assets for $family');
  final loader = FontLoader(family);
  for (final path in assets!) {
    loader.addFont(rootBundle.load(path));
  }
  await loader.load();
}

TypeMatcher<TextStyle> robotoFlexTypeface(int weight) => isA<TextStyle>()
    .having((style) => style.fontFamily, 'font family', 'Roboto Flex')
    .having(
      (style) => style.fontWeight?.value,
      'font weight',
      weight == 650 ? isIn([600, 650]) : weight,
    )
    .having((style) => style.fontVariations, 'font variations', [
      FontVariation('wght', weight.toDouble()),
      const FontVariation('wdth', 100),
    ]);

void expectRobotoFlexStyle(
  TextStyle? style, {
  required double size,
  required double lineHeight,
  required int weight,
  String? role,
  double? letterSpacing,
  Color? color,
}) {
  expect(style, isNotNull, reason: role);
  expect(
    style,
    robotoFlexTypeface(weight)
        .having((style) => style.fontSize, 'font size', size)
        .having(
          (style) => style.height,
          'height',
          closeTo(lineHeight / size, 0.001),
        )
        .having(
          (style) => style.letterSpacing,
          'letter spacing',
          letterSpacing ?? anything,
        )
        .having((style) => style.color, 'color', color ?? anything),
    reason: role,
  );
}

void expectRussianPhoneTypography(WidgetTester tester, Finder screen) {
  expect(screen, findsOneWidget);
  final context = tester.element(screen);
  expect(MediaQuery.sizeOf(context), const Size(375, 667));
  expect(Localizations.localeOf(context), const Locale('ru'));
  expect(MediaQuery.textScalerOf(context).scale(10), closeTo(13, 0.001));
  expect(tester.takeException(), isNull);
  expectRobotoFlexStyle(
    Theme.of(context).textTheme.bodyMedium,
    size: 16,
    lineHeight: 24,
    weight: 400,
    role: 'bodyMedium',
  );
}
