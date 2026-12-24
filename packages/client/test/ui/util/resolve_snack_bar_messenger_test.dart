import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/components/tentura_sheet_snack_bar_host.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/undo_snack_bar.dart';

void main() {
  testWidgets('snackbar routing follows the app, pane and open sheet', (
    tester,
  ) async {
    late BuildContext outside;
    late BuildContext page;
    final sheet = find.byType(TenturaSheetSnackBarHost);
    final pane = find.byType(PaneScaffoldMessenger);
    final bar = find.byType(SnackBar);
    Iterable<Finder> messages(String text) => [
      find.text(text, findRichText: true),
      find.widgetWithText(SnackBarAction, 'Undo'),
    ];
    void showUndo(BuildContext context, String text) {
      expect(
        showUndoSnackBar(context, text: text, undoLabel: 'Undo', onUndo: () {}),
        isNotNull,
      );
    }

    final bare = Builder(builder: (_) => const SizedBox());
    await tester.pumpWidget(bare);
    final context = tester.element(find.byWidget(bare));
    expect(snackbarKey.currentState, isNull);
    expect(showSnackBar(context, text: 'Discarded status'), isNull);
    expect(
      showUndoSnackBar(
        context,
        text: 'Discarded undo',
        undoLabel: 'Undo',
        onUndo: () => fail('A dropped bar cannot be undone'),
      ),
      isNull,
    );
    await tester.pump();
    expect(bar, findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      Builder(
        builder: (context) {
          outside = context;
          return MaterialApp(
            theme: TenturaTheme.light(),
            scaffoldMessengerKey: snackbarKey,
            home: Scaffold(
              body: TenturaResponsiveScope(
                child: PaneScaffoldMessenger(
                  child: Scaffold(
                    body: Builder(
                      builder: (context) {
                        page = context;
                        return const SizedBox.expand();
                      },
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
    expect(ScaffoldMessenger.maybeOf(outside), isNull);
    expect(showSnackBar(outside, text: 'App message'), isNotNull);
    await tester.pumpAndSettle();
    expect(bar, findsOneWidget);
    expect(find.text('App message', findRichText: true), findsOneWidget);
    expect(find.descendant(of: pane, matching: bar), findsNothing);
    snackbarKey.currentState!.removeCurrentSnackBar();
    await tester.pumpAndSettle();

    showUndo(outside, 'App undo');
    await tester.pumpAndSettle();
    expect(bar, findsOneWidget);
    expect(find.text('App undo'), findsOneWidget);
    expect(find.descendant(of: pane, matching: bar), findsNothing);
    snackbarKey.currentState!.removeCurrentSnackBar();
    await tester.pumpAndSettle();

    showUndo(page, 'Pane message');
    await tester.pumpAndSettle();
    expect(find.descendant(of: pane, matching: bar), findsOneWidget);
    expect(find.text('Pane message'), findsOneWidget);
    ScaffoldMessenger.of(page).removeCurrentSnackBar();
    await tester.pumpAndSettle();

    final closed = showTenturaAdaptiveSheet<void>(
      context: page,
      showSnackBars: true,
      builder: (_) => const Text('Open sheet'),
    );
    await tester.pumpAndSettle();
    final sheetBar = find.descendant(of: sheet, matching: bar);
    expect(showSnackBar(page, text: 'Sheet status'), isNotNull);
    await tester.pumpAndSettle();
    expect(sheetBar, findsOneWidget);
    expect(find.text('Sheet status', findRichText: true), findsOneWidget);

    showUndo(page, 'Sheet message');
    await tester.pumpAndSettle();
    expect(bar, findsOneWidget);
    for (final finder in messages('Sheet message')) {
      expect(find.descendant(of: sheetBar, matching: finder), findsOneWidget);
    }
    Navigator.of(tester.element(sheet)).pop();
    await tester.pumpAndSettle();
    await closed;
  });
}
