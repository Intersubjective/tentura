import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/components/tentura_confirm_dialog.dart';

/// Check both the displayed actions and the order exposed to assistive tech.
Future<void> expectSharedConfirm(
  WidgetTester tester, {
  required String title,
  required String cancelLabel,
  required String confirmLabel,
  required bool destructive,
}) async {
  final dialog = find.byType(TenturaConfirmDialog);
  expect(dialog, findsOneWidget);
  expect(tester.widget<TenturaConfirmDialog>(dialog).destructive, destructive);
  Finder inside(Finder matching) =>
      find.descendant(of: dialog, matching: matching);
  expect(inside(find.text(title)), findsOneWidget);
  expect(
    tester.widget<AlertDialog>(inside(find.bySubtype<AlertDialog>())).actions,
    [
      tester.widget(inside(find.widgetWithText(TextButton, cancelLabel))),
      tester.widget(inside(find.widgetWithText(FilledButton, confirmLabel))),
    ],
  );

  final semantics = tester.ensureSemantics();
  try {
    await tester.pump();
    final cancel = find.bySemanticsLabel(cancelLabel);
    final confirm = find.bySemanticsLabel(confirmLabel);
    expect(cancel, findsOneWidget);
    expect(confirm, findsOneWidget);
    final cancelNode = tester.getSemantics(cancel);
    final confirmNode = tester.getSemantics(confirm);
    expect(cancelNode.flagsCollection.isButton, isTrue);
    expect(confirmNode.flagsCollection.isButton, isTrue);

    final order = <SemanticsNode>[];
    void visit(SemanticsNode node) {
      if (node == cancelNode || node == confirmNode) order.add(node);
      node
          .debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)
          .forEach(visit);
    }

    visit(cancelNode.owner!.rootSemanticsNode!);
    expect(order, [cancelNode, confirmNode]);
  } finally {
    semantics.dispose();
  }
}
