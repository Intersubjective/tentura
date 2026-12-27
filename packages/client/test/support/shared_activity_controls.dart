import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'a11y_spoken.dart';

Widget activityControlsHost(Widget child, {ThemeData? theme}) => MaterialApp(
  locale: const Locale('en'),
  theme: theme ?? TenturaTheme.light(),
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  home: TenturaResponsiveScope(
    child: Scaffold(body: Center(child: child)),
  ),
);

// Discover the public components through their real callers so the same
// regression tests compile before the design-system classes are introduced.
final sharedDismiss = find.byWidgetPredicate(
  (widget) => widget.runtimeType.toString() == 'TenturaDismissButton',
  description: 'TenturaDismissButton',
);
final sharedUnreadDot = find.byWidgetPredicate(
  (widget) => widget.runtimeType.toString() == 'TenturaUnreadDot',
  description: 'TenturaUnreadDot',
);

void expectDismissTarget(WidgetTester tester, Finder target) {
  expect(target, findsOneWidget);
  final size = tester.getSize(target);
  expect(size.width, greaterThanOrEqualTo(48));
  expect(size.height, greaterThanOrEqualTo(48));
}

void expectDismissSemantics(WidgetTester tester, String label) {
  final named = find.bySemanticsLabel(label);
  expect(named, findsOneWidget);
  expect(spokenCount(label), 1, reason: spokenNodes().join(' | '));
  final data = tester.getSemantics(named).getSemanticsData();
  expect(data.flagsCollection.isButton, isTrue);
  expect(data.hasAction(SemanticsAction.tap), isTrue);
  final tooltip = find.byTooltip(label);
  expect(tooltip, findsOneWidget);
  expect(tester.widget<Tooltip>(tooltip).excludeFromSemantics, isTrue);
}

void expectUnreadDot(WidgetTester tester, Finder dot, {Color? ring}) {
  expect(dot, findsOneWidget);
  final tt = tester.element(dot).tt;
  expect(tester.getSize(dot), Size.square(tt.unreadDotSize));

  final circle = find.descendant(
    of: dot,
    matchRoot: true,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is DecoratedBox &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).shape == BoxShape.circle,
    ),
  );
  expect(circle, findsOneWidget);
  final decoration =
      tester.widget<DecoratedBox>(circle).decoration as BoxDecoration;
  expect(
    decoration.color,
    Theme.of(tester.element(dot)).colorScheme.primary,
  );
  expect(
    decoration.border,
    ring == null ? isNull : Border.all(color: ring, width: tt.tightGap),
  );
}
