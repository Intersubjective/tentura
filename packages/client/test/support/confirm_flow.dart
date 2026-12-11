import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'phone_surface.dart';

Future<void> useConfirmPhone(WidgetTester tester) async {
  await usePhoneSurface(tester);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = kPhoneSurface;
  addTearDown(tester.view.reset);
}

Widget confirmFlowApp(
  Widget home, {
  Locale locale = const Locale('ru'),
  List<NavigatorObserver> navigatorObservers = const [],
}) => MaterialApp(
  navigatorObservers: navigatorObservers,
  locale: locale,
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  theme: TenturaTheme.light(),
  home: TenturaResponsiveScope(child: home),
);

Future<void> tapAndSettle(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await tester.pumpAndSettle();
}

bool confirmFollowsCancel(WidgetTester tester, Finder cancel, Finder confirm) {
  final first = tester.getCenter(cancel);
  final last = tester.getCenter(confirm);
  return first.dy == last.dy ? first.dx < last.dx : first.dy < last.dy;
}

({(Color?, Color?)? actual, (Color, Color) expected}) captureDestructiveColors(
  WidgetTester tester,
  String label,
) {
  final button = find.widgetWithText(FilledButton, label);
  final textContext = tester.element(find.text(label));
  final scheme = Theme.of(textContext).colorScheme;
  return (
    actual: button.evaluate().isEmpty
        ? null
        : (
            tester
                .widget<Material>(
                  find.descendant(of: button, matching: find.byType(Material)),
                )
                .color,
            DefaultTextStyle.of(textContext).style.color,
          ),
    expected: (scheme.error, scheme.onError),
  );
}
