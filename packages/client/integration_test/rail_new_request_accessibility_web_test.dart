import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

String? _ownName(web.Element element) =>
    element.getAttribute('aria-label') ??
    (element.querySelector('flt-semantics') == null
        ? element.textContent
        : null);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final (language, name) in [
    ('en', 'New request'),
    ('ru', 'Новый запрос'),
  ]) {
    testWidgets('desktop Chrome exposes $name on the rail button itself', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(language),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: const TenturaResponsiveScope(
            child: HomeRailFrame(
              selectedTab: HomeTab.work,
              child: Scaffold(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final railFab = find.descendant(
        of: find.byType(NavigationRail),
        matching: find.byType(FloatingActionButton),
      );
      final id = tester.getSemantics(railFab).id;
      final button = web.document.getElementById('flt-semantic-node-$id');
      expect(
        button,
        isNotNull,
        reason: 'The rail FAB has a browser semantics element',
      );
      final groups = web.document.querySelectorAll(
        'flt-semantics[role="group"]',
      );
      final namedGroups = [
        for (var index = 0; index < groups.length; index++)
          if (_ownName(groups.item(index)! as web.Element) == name) index,
      ];
      expect(
        (
          role: button!.getAttribute('role'),
          tabIndex: button.getAttribute('tabindex'),
          ownName: _ownName(button),
          namedGroups: namedGroups.length,
        ),
        (role: 'button', tabIndex: '0', ownName: name, namedGroups: 0),
      );
    });
  }
}
