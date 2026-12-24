import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';

final surfaceThemes = [
  ('light', TenturaTheme.light()),
  ('dark', TenturaTheme.dark()),
];

Future<void> pumpSurfaceWidget(
  WidgetTester tester,
  ThemeData theme,
  Widget child,
) async {
  await usePhoneSurface(tester);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      locale: const Locale('ru'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(body: Center(child: child)),
      ),
    ),
  );
}
