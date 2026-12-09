import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/ui/widget/rejection_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';

void main() {
  for (final (label, open, title, hint) in [
    (
      'rejection',
      showRejectionDialog,
      (L10n l10n) => l10n.rejectionDialogTitle,
      (L10n l10n) => l10n.rejectionDialogHint,
    ),
    (
      'invitation decline',
      showInviteDeclineDialog,
      (L10n l10n) => l10n.inviteDeclineDialogTitle,
      (L10n l10n) => l10n.rejectionDialogHint,
    ),
    (
      'Activity dismissal',
      showInboxDismissDialog,
      (L10n l10n) => l10n.inboxDismissDialogTitle,
      (L10n l10n) => l10n.inboxDismissDialogHint,
    ),
  ]) {
    testWidgets('$label saves a multiline note on a Russian phone', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () async => result = await open(context),
                child: const Text('Open dialog'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open dialog'));
      await tester.pumpAndSettle();

      final field = find.byType(TextField);
      final input = tester.widget<TextField>(field);
      expect(input.maxLines, greaterThan(1));
      expect(input.textInputAction, TextInputAction.newline);
      expect(input.maxLength, 200);
      expect(find.text(title(l10n)), findsOneWidget);
      expect(find.text(hint(l10n)), findsOneWidget);
      expect(find.text(l10n.buttonCancel).hitTestable(), findsOneWidget);

      final note = 'Первая строка\n${List.filled(180, '🌻').join()}';
      await tester.enterText(field, '  $note  ');
      await tester.tap(find.text(l10n.buttonOk).hitTestable());
      await tester.pumpAndSettle();

      expect(result, note);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('dismiss dialog cancel does not use disposed controller', (
    tester,
  ) async {
    String? result = 'pending';

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  result = await showInboxDismissDialog(context);
                },
                child: const Text('Open dialog'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open dialog'));
    await tester.pumpAndSettle();

    expect(find.text('Remove from Activity?'), findsOneWidget);
    expect(find.text('Optional note — only you can see it'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(result, isNull);
    expect(tester.takeException(), isNull);
  });
}
