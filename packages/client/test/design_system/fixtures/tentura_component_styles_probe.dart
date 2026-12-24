import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/count_badge_expectations.dart';
import '../../support/phone_surface.dart';

Future<void> _pump(
  WidgetTester tester,
  ThemeData theme,
  WidgetBuilder build, {
  double scale = 1,
}) => tester.pumpWidget(
  MaterialApp(
    theme: theme,
    locale: const Locale('ru'),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(
      body: Center(child: Builder(builder: build)),
    ),
  ),
);

void registerComponentStyles({
  required ButtonStyle? Function(BuildContext) buttonStyle,
  required BadgeThemeData? Function(BuildContext) badgeStyle,
  required TenturaCountBadge? Function(int) neutralCount,
  required TenturaCountBadge? Function(int) attentionCount,
}) {
  for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
    final mode = theme.brightness.name;
    final scheme = theme.colorScheme;

    testWidgets(
      'attention button has tertiary fill and onTertiary text in $mode mode',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        ButtonStyle? style;
        await _pump(
          tester,
          theme,
          (context) => FilledButton(
            style: style = buttonStyle(context),
            onPressed: () {},
            child: const Text('Проверить'),
          ),
        );
        final surface = find.descendant(
          of: find.byType(FilledButton),
          matching: find.byType(Material),
        );
        final label = find.text('Проверить');
        expect(
          (
            tester.widget<Material>(surface).color,
            tester.renderObject<RenderParagraph>(label).text.style?.color,
          ),
          (scheme.tertiary, scheme.onTertiary),
        );
        expect(
          style,
          isNotNull,
          reason: 'The button explicitly opts into attention',
        );
      },
    );

    testWidgets(
      'attention badge has tertiary fill and onTertiary text in $mode mode',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        BadgeThemeData? style;
        await _pump(tester, theme, (context) {
          style = badgeStyle(context);
          const badge = Badge(label: Text('3'));
          return style == null ? badge : BadgeTheme(data: style!, child: badge);
        });
        final pill = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byType(Badge),
            matching: find.byType(DecoratedBox),
          ),
        );
        final label = find.text('3');
        expect(
          (
            (pill.decoration as ShapeDecoration).color,
            tester.renderObject<RenderParagraph>(label).text.style?.color,
          ),
          (scheme.tertiary, scheme.onTertiary),
        );
        expect(
          style,
          isNotNull,
          reason: 'The badge explicitly opts into attention',
        );
      },
    );
  }

  final theme = TenturaTheme.light();
  final tokens = theme.extension<TenturaTokens>()!;
  for (final (variant, build, background, foreground) in [
    ('neutral', neutralCount, tokens.neutralCounter, tokens.onNeutralCounter),
    (
      'attention',
      attentionCount,
      tokens.attentionCounter,
      tokens.onAttentionCounter,
    ),
  ]) {
    testWidgets(
      'the $variant count badge shows a tabular count at 1× and 2× text size',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        final count = build(7);
        final badge = find.byType(TenturaCountBadge);
        final pill = countBadgePill(badge);
        final label = find.descendant(of: badge, matching: find.text('7'));
        await _pump(tester, theme, (_) => count ?? const SizedBox.shrink());
        expect(
          badge,
          findsOneWidget,
          reason: 'The $variant constructor renders a count',
        );
        expectCountBadge(
          tester,
          badge: badge,
          count: '7',
          background: background,
          foreground: foreground,
        );
        final baseSize = tester.getSize(pill);

        await _pump(tester, theme, (_) => count!, scale: 2);
        expectCountBadge(
          tester,
          badge: badge,
          count: '7',
          background: background,
          foreground: foreground,
        );
        final paragraph = tester.renderObject<RenderParagraph>(label);
        final painter = TextPainter(
          text: paragraph.text,
          textDirection: TextDirection.ltr,
          textScaler: const TextScaler.linear(2),
        )..layout();
        addTearDown(painter.dispose);
        final pillRect = tester.getRect(pill);
        final labelRect = tester.getRect(label);
        expect(paragraph.textScaler.scale(12), 24);
        expect(pillRect.height, greaterThan(baseSize.height));
        expect(labelRect.width, greaterThanOrEqualTo(painter.width));
        expect(labelRect.height, greaterThanOrEqualTo(painter.height));
        expect(pillRect.top, lessThanOrEqualTo(labelRect.top));
        expect(pillRect.bottom, greaterThanOrEqualTo(labelRect.bottom));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
