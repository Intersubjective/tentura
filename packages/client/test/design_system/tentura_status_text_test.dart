import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

import '../support/phone_surface.dart';

TenturaTone _attentionTone() {
  final tone = TenturaTone.values.asNameMap()['attention'];
  expect(tone, isNotNull, reason: 'TenturaTone must offer the attention tone');
  return tone!;
}

Color _attentionColour(dynamic source) {
  // ignore: avoid_dynamic_calls -- keep assertions runnable before the role exists.
  return source.attention as Color;
}

void main() {
  group('attention status text', () {
    test('resolves attention and neutral to distinct theme colours', () {
      final attention = _attentionTone();
      for (final tokens in [TenturaTokens.light, TenturaTokens.dark]) {
        expect(tenturaToneColor(tokens, TenturaTone.neutral), tokens.textMuted);
        expect(tenturaToneColor(tokens, attention), _attentionColour(tokens));
      }
    });

    testWidgets(
      'paints status text from the light palette and follows theme overrides',
      (tester) async {
        await usePhoneSurface(tester);
        const message = 'Ожидает решения';
        final attention = _attentionTone();

        Future<Color?> renderedColour(ThemeData theme) async {
          await tester.pumpWidget(
            MaterialApp(
              locale: const Locale('ru'),
              supportedLocales: const [Locale('ru')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: theme,
              themeAnimationDuration: Duration.zero,
              home: Scaffold(
                body: TenturaStatusText(message, tone: attention),
              ),
            ),
          );
          final label = find.text(message);
          expect(label, findsOneWidget);
          return tester.widget<Text>(label).style?.color;
        }

        const palette = TenturaColorPalette.light;
        final theme = TenturaTheme.fromPalette(palette);
        expect(await renderedColour(theme), _attentionColour(palette));

        const customAttention = Color(0xFF56318C);
        final tokens = theme.extension<TenturaTokens>()!;
        final customTokens =
            Function.apply(tokens.copyWith, const [], {
                  #attention: customAttention,
                })
                as TenturaTokens;
        final customTheme = theme.copyWith(
          extensions: [
            ...theme.extensions.values.where(
              (value) => value is! TenturaTokens,
            ),
            customTokens,
          ],
        );
        expect(await renderedColour(customTheme), customAttention);
      },
    );
  });
}
