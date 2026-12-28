import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_message_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

Future<void> _pumpDialog(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => HelpOfferMessageDialog.show(
              context,
              title: 'Offer Help',
              hintText: 'How will you help?',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'text-only submit succeeds without selecting chips',
    (tester) async {
      HelpOfferDialogOutcome? outcome;

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: TenturaTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  outcome = await HelpOfferMessageDialog.show(
                    context,
                    title: 'Offer Help',
                    hintText: 'How will you help?',
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Offer help'),
            )
            .onPressed,
        isNull,
      );

      await tester.enterText(
        find.byKey(TestIds.key(TestIds.helpOfferMessage)),
        'I can help with the costume',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Offer help'));
      await tester.pumpAndSettle();

      expect(outcome, isNotNull);
      expect(outcome!.message, 'I can help with the costume');
      expect(outcome!.withdrawReasonWire, isNull);
    },
  );

  testWidgets(
    'submit is disabled on empty message when offering',
    (tester) async {
      await _pumpDialog(tester);
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Offer help'),
      );
      expect(button.onPressed, isNull);
    },
  );

  testWidgets(
    'slug round-trip: every CapabilityTag.slug is non-empty and unique',
    (tester) async {
      final slugs = CapabilityTag.values.map((t) => t.slug).toList();
      for (final slug in slugs) {
        expect(slug, isNotEmpty);
      }
      expect(slugs.toSet().length, equals(CapabilityTag.values.length));
      expect(CapabilityTag.fromSlug('manual_work'), CapabilityTag.manualWork);
    },
  );
}
