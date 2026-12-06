import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

const semanticColorSentinel = Color(0xFFFF00FF);

ThemeData withRemappedSemanticColors(ThemeData theme) => theme.copyWith(
  colorScheme: theme.colorScheme.copyWith(
    tertiary: semanticColorSentinel,
    onTertiary: semanticColorSentinel,
    tertiaryContainer: semanticColorSentinel,
    onTertiaryContainer: semanticColorSentinel,
    secondary: semanticColorSentinel,
    onSecondary: semanticColorSentinel,
    secondaryContainer: semanticColorSentinel,
    onSecondaryContainer: semanticColorSentinel,
  ),
);

Future<void> pumpSemanticColorSurface(
  WidgetTester tester,
  ThemeData theme,
  Widget body,
) => tester.pumpWidget(
  MaterialApp(
    locale: const Locale('ru'),
    theme: theme,
    themeAnimationDuration: Duration.zero,
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: TenturaResponsiveScope(child: Scaffold(body: body)),
  ),
);

void expectNoSemanticColorSentinel(Finder surface) {
  expect(surface, findsOneWidget);
  final descendants = find.descendant(
    of: surface,
    matching: find.byWidgetPredicate(
      (widget) => switch (widget) {
        Icon(:final color) => color == semanticColorSentinel,
        Text(:final style) => style?.color == semanticColorSentinel,
        DecoratedBox(decoration: BoxDecoration(:final color)) ||
        Container(
          decoration: BoxDecoration(:final color),
        ) => color == semanticColorSentinel,
        ColoredBox(:final color) => color == semanticColorSentinel,
        _ => false,
      },
    ),
  );
  expect(descendants, findsNothing);
}
