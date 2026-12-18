import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import 'confirm_flow.dart';

Finder pendingInviteRow(Finder title) => find
    .ancestor(
      of: title,
      matching: find.byWidgetPredicate(
        (widget) => widget is TenturaListRow || widget is ListTile,
      ),
    )
    .first;

Finder inviteRowMenu(Finder row) => find.descendant(
  of: row,
  matching: find.byWidgetPredicate((widget) => widget is PopupMenuButton),
);

Future<void> chooseInviteMenuAction(
  WidgetTester tester,
  Finder row,
  Finder action,
) async {
  final menu = inviteRowMenu(row);
  expect(menu, findsOneWidget, reason: 'The pending row has an overflow menu.');
  await tester.ensureVisible(menu);
  await tapAndSettle(tester, menu.hitTestable());
  expect(action.hitTestable(), findsOneWidget);
  await tapAndSettle(tester, action.hitTestable());
}
