import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

const floatingFieldTestGroup = 'Floating Field chrome';

const floatingFieldSurfaces = [Size(390, 844), Size(1440, 900)];

ThemeData floatingFieldTheme(Brightness brightness) =>
    brightness == Brightness.dark ? TenturaTheme.dark() : TenturaTheme.light();

Future<void> pumpFloatingFieldControl(
  WidgetTester tester,
  Widget child, {
  required Size size,
  required Brightness brightness,
  Locale locale = const Locale('en'),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: floatingFieldTheme(brightness),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(body: Center(child: child)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The painted surface may be a decoration or a Material, and its shadow
/// can be on a wrapper outside it. Read both without pinning a wrapper tree.
List<({Color? fill, List<BoxShadow>? shadows, Object? outline})>
floatingSurfaces(Finder scope) => [
  for (final element in scope.evaluate())
    switch (element.widget) {
      final Widget widget when widget is DecoratedBox || widget is Ink =>
        switch (widget is DecoratedBox
            ? widget.decoration
            : (widget as Ink).decoration) {
          BoxDecoration(
            :final color,
            :final boxShadow,
            :final border,
            :final borderRadius,
          ) =>
            (fill: color, shadows: boxShadow, outline: (border, borderRadius)),
          ShapeDecoration(:final color, :final shadows, :final shape) => (
            fill: color,
            shadows: shadows,
            outline: shape,
          ),
          _ => (fill: null, shadows: null, outline: null),
        },
      Material(:final color, :final shape, :final borderRadius) => (
        fill: color,
        shadows: null,
        outline: shape ?? borderRadius,
      ),
      _ => (fill: null, shadows: null, outline: null),
    },
];

Finder floatingSurfaceWidgets() => find.byWidgetPredicate(
  (widget) => widget is DecoratedBox || widget is Material || widget is Ink,
);

Finder floatingControlSurfaces(Finder control) => find.descendant(
  of: control,
  matching: floatingSurfaceWidgets(),
  matchRoot: true,
);

/// Pins the shared recipe by observing the shadow on each real control rather
/// than importing a token that doesn't exist on the baseline.
Matcher paintsFloatingShadow(Brightness brightness) => contains(
  unorderedEquals([
    BoxShadow(
      color: Colors.black.withValues(
        alpha: brightness == Brightness.dark ? 0.32 : 0.12,
      ),
      offset: const Offset(0, 2),
      blurRadius: 8,
    ),
    if (brightness == Brightness.dark)
      BoxShadow(color: Colors.white.withValues(alpha: 0.08), spreadRadius: 1),
  ]),
);

void expectFloatingCard(
  List<({Color? fill, List<BoxShadow>? shadows, Object? outline})> surfaces,
  Color card,
  Brightness brightness,
) {
  expect(
    [surfaces.map((s) => s.fill), surfaces.map((s) => s.shadows)],
    [contains(card), paintsFloatingShadow(brightness)],
  );
}

TextStyle paintedFieldTextStyle(WidgetTester tester, Finder text) =>
    (tester
                .widget<RichText>(
                  find.descendant(of: text, matching: find.byType(RichText)),
                )
                .text
            as TextSpan)
        .style!;
