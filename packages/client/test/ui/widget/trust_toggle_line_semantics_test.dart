import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/trust_toggle_line.dart';

import '../../support/a11y_spoken.dart';

void main() {
  for (final language in ['en', 'ru']) {
    for (final trusts in [false, true]) {
      testWidgets(
        'the ${trusts ? 'on' : 'off'} trust switch announces one actionable state in $language',
        (tester) async {
          final locale = Locale(language);
          final l10n = lookupL10n(locale);
          final label = trusts
              ? l10n.trustSentenceOneWayOut
              : l10n.profileTrustNotYet;
          await tester.pumpWidget(
            MaterialApp(
              locale: locale,
              theme: TenturaTheme.light(),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: Scaffold(
                body: TrustToggleLine(
                  trusts: trusts,
                  onChanged: (_) {},
                  // The profile supplies a tap handler for the visible text.
                  onTextTap: () {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            tester.getSemantics(find.byType(Switch)),
            isSemantics(
              label: label,
              hasToggledState: true,
              isToggled: trusts,
              hasTapAction: true,
            ),
          );
          expect(find.bySemanticsLabel(label), findsOneWidget);
          expect(spokenCount(label), 1, reason: spokenNodes().join(' | '));
        },
      );
    }
  }
}
