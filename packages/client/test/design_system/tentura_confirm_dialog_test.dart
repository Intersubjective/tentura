import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../support/phone_surface.dart';

void main() {
  const confirmKey = ValueKey('confirm-delete');
  for (final compact in [true, false]) {
    for (final request in [false, true]) {
      testWidgets(
        'Delete ${request ? 'Request' : 'message'}: ${compact ? 'compact RU' : 'wide EN'}',
        (tester) async {
          if (compact) {
            await usePhoneSurface(tester);
          } else {
            await tester.binding.setSurfaceSize(const Size(1440, 900));
            addTearDown(() => tester.binding.setSurfaceSize(null));
          }
          final locale = Locale(compact ? 'ru' : 'en');
          final l10n = lookupL10n(locale);
          final label = request
              ? l10n.deleteBeacon
              : l10n.beaconRoomActionDeleteMessage;
          final title = request
              ? l10n.beaconDeleteOpenTitle
              : l10n.beaconRoomDeleteMessageConfirmTitle;
          final body = request
              ? l10n.beaconDeleteOpenBody
              : l10n.beaconRoomDeleteMessageConfirmBody;
          final results = <bool?>[];
          await tester.pumpWidget(
            MaterialApp(
              locale: locale,
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              theme: compact ? TenturaTheme.dark() : TenturaTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () async {
                      results.add(
                        await TenturaConfirmDialog.show(
                          context: context,
                          title: title,
                          content: body,
                          destructive: true,
                          confirmLabel: label,
                          confirmKey: confirmKey,
                        ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          );
          Future<void> open() async {
            await tester.tap(find.text('Open'));
            await tester.pumpAndSettle();
          }

          await open();
          final confirm = find.byKey(confirmKey);
          final context = tester.element(confirm);
          final scheme = Theme.of(context).colorScheme;
          final cancel = find.widgetWithText(
            TextButton,
            MaterialLocalizations.of(context).cancelButtonLabel,
          );
          expect(find.text(title), findsOneWidget);
          expect(find.text(body), findsOneWidget);
          expect(find.widgetWithText(FilledButton, label), findsOneWidget);
          expect(tester.widget(confirm), isA<FilledButton>());
          final actualColors = (
            tester
                .widget<Material>(
                  find.descendant(
                    of: confirm,
                    matching: find.byType(Material),
                  ),
                )
                .color,
            DefaultTextStyle.of(tester.element(find.text(label))).style.color,
          );
          expect(actualColors, (scheme.error, scheme.onError));
          final cancelPosition = tester.getCenter(cancel);
          final confirmPosition = tester.getCenter(confirm);
          if (cancelPosition.dy == confirmPosition.dy) {
            expect(cancelPosition.dx, lessThan(confirmPosition.dx));
          } else {
            expect(cancelPosition.dy, lessThan(confirmPosition.dy));
          }
          expect(tester.takeException(), isNull);

          await tester.tap(cancel);
          await tester.pumpAndSettle();
          await open();
          await tester.tap(confirm);
          await tester.pumpAndSettle();
          expect(results, [false, true]);
        },
      );
    }
  }

  testWidgets('omits empty slots and names the title-less dialog', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      const label = 'Confirm deletion';
      await tester.pumpWidget(
        const MaterialApp(
          home: TenturaConfirmDialog(
            semanticLabel: label,
            confirmKey: confirmKey,
          ),
        ),
      );
      final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
      expect(dialog.title, isNull);
      expect(dialog.content, isNull);
      expect(find.bySemanticsLabel(label), findsOneWidget);
      expect(find.byKey(confirmKey), findsOneWidget);
    } finally {
      handle.dispose();
    }
  });
}
