import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/ui/widget/activity_offer_bounded_shell.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';
import '../../support/shared_activity_controls.dart';

Future<void> _pumpOffer(
  WidgetTester tester, {
  required VoidCallback onDismiss,
}) async {
  await usePhoneSurface(tester);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ru'),
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: ActivityOfferBoundedShell(
              leading: const Icon(Icons.person_outline),
              headline: 'Анна предложила помощь',
              whyLine: 'Могу помочь завтра',
              createdAt: DateTime.utc(2026, 6, 19),
              showUnseenDot: true,
              onBodyTap: () {},
              onDismiss: onDismiss,
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('an offer has a shared dismiss button with one spoken label', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      var dismissals = 0;
      await _pumpOffer(tester, onDismiss: () => dismissals++);

      expect(find.text('Анна предложила помощь'), findsOneWidget);
      expect(find.text('Могу помочь завтра'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final target = find.byKey(TestIds.key(TestIds.inboxDismiss));
      expectDismissTarget(tester, target);
      expectDismissTarget(tester, sharedDismiss);
      final keyedButton = find.descendant(
        of: sharedDismiss,
        matching: target,
        matchRoot: true,
      );
      final buttonUnderKey = find.descendant(
        of: target,
        matching: sharedDismiss,
      );
      expect(
        keyedButton.evaluate().length + buttonUnderKey.evaluate().length,
        1,
        reason: 'The inbox dismiss key and shared button belong to one target',
      );
      expectDismissSemantics(
        tester,
        lookupL10n(const Locale('ru')).inboxDismissTooltip,
      );
      await tester.tap(target);
      expect(dismissals, 1);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('an unread offer uses a shared unread dot with a surface ring', (
    tester,
  ) async {
    await _pumpOffer(tester, onDismiss: () {});
    final context = tester.element(find.byType(ActivityOfferBoundedShell));
    expectUnreadDot(
      tester,
      sharedUnreadDot,
      ring: Theme.of(context).colorScheme.surfaceContainerLow,
    );
  });
}
