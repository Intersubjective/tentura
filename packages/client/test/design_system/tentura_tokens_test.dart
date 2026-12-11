import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

List<Color> _containers(TenturaTokens tokens) => [
  tokens.goodContainer,
  tokens.onGoodContainer,
];

void main() {
  test('sky border blends brand ink at 40 percent over the card', () {
    for (final palette in [
      TenturaColorPalette.light,
      TenturaColorPalette.dark,
    ]) {
      final expected = Color.alphaBlend(
        palette.brand.withValues(alpha: 0.4),
        palette.card,
      );

      expect(palette.brandBorder, expected, reason: palette.brightness.name);
      expect(
        TenturaTokens.fromPalette(palette).skyBorder,
        expected,
        reason: palette.brightness.name,
      );
    }
  });

  group('Semantic colors', () {
    test(
      'expose success containers through the typed ThemeExtension API',
      () async {
        final flutter = await Process.run('which', ['flutter']);
        expect(flutter.exitCode, 0, reason: flutter.stderr.toString());
        final executable = File((flutter.stdout as String).trim());
        final bin = File(executable.resolveSymbolicLinksSync()).parent.path;
        final fixture = File(
          'test/design_system/fixtures/success_container_token_api.dart',
        ).absolute.path;
        final contexts = AnalysisContextCollection(
          includedPaths: [fixture],
          sdkPath: '$bin/cache/dart-sdk',
        );
        try {
          final result = await contexts
              .contextFor(fixture)
              .currentSession
              .getErrors(fixture);
          expect(result, isA<ErrorsResult>());
          expect(
            (result as ErrorsResult).diagnostics
                .where((diagnostic) => diagnostic.severity == Severity.error)
                .map((diagnostic) => diagnostic.message),
            isEmpty,
          );
        } finally {
          await contexts.dispose();
        }
      },
    );

    const lightContainers = [Color(0xFFB7F1C4), Color(0xFF00210C)];
    const darkContainers = [Color(0xFF00522A), Color(0xFFB7F1C4)];

    test('expose the exact light and dark success colors from the palette', () {
      final light = TenturaTokens.fromPalette(TenturaColorPalette.light);
      final dark = TenturaTokens.fromPalette(TenturaColorPalette.dark);

      expect(
        [
          [light.good, ..._containers(light)],
          [dark.good, ..._containers(dark)],
        ],
        [
          [const Color(0xFF047857), ...lightContainers],
          [const Color(0xFF7DDB9E), ...darkContainers],
        ],
      );
    });

    test('preserve or override each success container color on copy', () {
      final light = TenturaTokens.light;
      const background = Color(0xFF123456);
      const foreground = Color(0xFF654321);

      expect(
        [
          _containers(light.copyWith()),
          _containers(light.copyWith(goodContainer: background)),
          _containers(light.copyWith(onGoodContainer: foreground)),
        ],
        [
          lightContainers,
          [background, lightContainers.last],
          [lightContainers.first, foreground],
        ],
      );
    });

    test('interpolate both success container colors between themes', () {
      final light = TenturaTokens.light;
      final dark = TenturaTokens.dark;
      expect(
        [
          _containers(light.lerp(dark, 0)),
          _containers(light.lerp(dark, 0.5)),
          _containers(light.lerp(dark, 1)),
        ],
        [
          lightContainers,
          [
            Color.lerp(lightContainers.first, darkContainers.first, 0.5),
            Color.lerp(lightContainers.last, darkContainers.last, 0.5),
          ],
          darkContainers,
        ],
      );
    });

    test('preserve both success container colors at every window size', () {
      expect(
        {
          for (final size in WindowClass.values)
            size: [
              _containers(TenturaTokens.light.applyWindowClass(size)),
              _containers(TenturaTokens.dark.applyWindowClass(size)),
            ],
        },
        {
          for (final size in WindowClass.values)
            size: [lightContainers, darkContainers],
        },
      );
    });

    for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
      test('keep success separate from ${theme.brightness.name} attention', () {
        final tokens = theme.extension<TenturaTokens>()!;
        final scheme = theme.colorScheme;

        expect(
          [tokens.good, ..._containers(tokens)],
          theme.brightness == Brightness.light
              ? [const Color(0xFF047857), ...lightContainers]
              : [const Color(0xFF7DDB9E), ...darkContainers],
        );
        expect(scheme.tertiary, isNot(tokens.good));
        expect(scheme.tertiaryContainer, isNot(tokens.goodContainer));
        expect(scheme.onTertiaryContainer, isNot(tokens.onGoodContainer));
      });
    }
  });
}
