import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_author_confirm_sheets.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('HUD confirm has one named and actionable browser button', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      bool? confirmed;
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  confirmed = await showBeaconHudMarkEnoughHelpConfirmSheet(
                    context: context,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      const id = TestIds.beaconHudMarkEnoughHelpConfirm;
      const selector = 'flt-semantics[flt-semantics-identifier="$id"]';
      expect(web.document.querySelectorAll(selector).length, 1);
      final button = web.document.querySelector(selector);
      expect(button?.getAttribute('role'), 'button');
      expect(
        button?.getAttribute('aria-label') ?? button?.textContent,
        l10n.beaconHudConfirmMarkEnoughHelpAction,
      );
      expect(button?.querySelector('flt-semantics'), isNull);

      tester.semantics.tap(
        find.semantics.byPredicate(
          (node) => node.getSemanticsData().identifier == id,
        ),
      );
      await tester.pumpAndSettle();
      expect(confirmed, isTrue);
    } finally {
      semantics.dispose();
    }
  });
}
