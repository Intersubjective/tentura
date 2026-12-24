import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_baton_create_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Escape protects the typed baton ask', (tester) async {
    const locale = Locale('ru');
    final copy = TenturaSheetDiscardCopy.composer(lookupL10n(locale));
    const draft = 'Кто сможет помочь?';
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: locale,
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () => unawaited(
                showRoomBatonCreateSheet(
                  context,
                  participants: const [],
                  onAsk: (_, _) => fail('Dismissal must not submit the baton'),
                ),
              ),
              child: const Text('Open baton'),
            ),
          ),
        ),
      ),
    );

    final open = find.text('Open baton');
    final field = find.byType(TextField);
    Future<void> escape() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await pumpSettleBounded(tester);
    }

    await tapAndSettle(tester, open);
    await tester.enterText(field, draft);
    await tester.pump();
    await escape();
    expect(find.text(copy.title), findsOneWidget);
    await tapAndSettle(tester, find.text(copy.cancelLabel));
    expect(find.text(draft), findsOneWidget);

    await tapAndSettle(tester, field);
    await escape();
    await tapAndSettle(tester, find.text(copy.confirmLabel));
    expect(field, findsNothing);

    await tapAndSettle(tester, open);
    expect(field, findsOneWidget);
    await escape();
    expect(field, findsNothing);
    expect(find.byType(TenturaConfirmDialog), findsNothing);
  });

  testWidgets('Escape asks before discarding a draft in an open sheet', (
    tester,
  ) async {
    const draft = 'A note to keep';
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final closed = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () => unawaited(
                showTenturaAdaptiveSheet<void>(
                  context: context,
                  builder: (_) => ListenableBuilder(
                    listenable: controller,
                    builder: (_, _) => TenturaSheetDismissGuard(
                      isDirty: controller.text.isNotEmpty,
                      child: TenturaSheetBody(
                        header: const TenturaSheetHeader(title: 'Edit note'),
                        child: TextField(controller: controller),
                      ),
                    ),
                  ),
                ).then(closed.complete),
              ),
              child: const Text('Open editor'),
            ),
          ),
        ),
      ),
    );
    await tapAndSettle(tester, find.text('Open editor'));
    final field = find.byType(TextField);
    final dialog = find.byType(TenturaConfirmDialog);
    final copy = TenturaSheetDiscardCopy.composer(
      L10n.of(tester.element(field))!,
    );
    await tester.enterText(field, draft);
    await tester.pump();

    Future<void> askToDiscard() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await pumpSettleBounded(tester);
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.text(copy.title)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text(copy.body)),
        findsOneWidget,
      );
      expect(field, findsOneWidget);
      expect(closed.isCompleted, isFalse);
    }

    await askToDiscard();
    await tapAndSettle(tester, find.text(copy.cancelLabel));
    expect(dialog, findsNothing);
    expect(find.text(draft), findsOneWidget);
    expect(closed.isCompleted, isFalse);

    await tapAndSettle(tester, field);
    await askToDiscard();
    await tapAndSettle(tester, find.text(copy.confirmLabel));
    expect(dialog, findsNothing);
    expect(field, findsNothing);
    expect(closed.isCompleted, isTrue);
  });
}
