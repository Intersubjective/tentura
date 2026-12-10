import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_text_body.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real room message is deleted only after confirmation', (
    tester,
  ) async {
    await launchApp(app.main);
    await pumpSettleBounded(tester);
    final fixture = await bootstrapFixture(
      runId: uniqueRunId('confirm-delete'),
    );
    await logout(tester);
    await loginAs(tester, fixture.authorEmail);
    final id = await createPublishedBeacon(
      title: uniqueRequestTitle('Deletion confirmation'),
    );
    await goToPath(tester, '$kPathBeaconView/$id');
    await pumpUntilVisible(
      tester,
      find.byKey(TestIds.key(TestIds.roomMessageInput)),
    );
    final message = await sendRoomMessage(
      tester,
      'Check before deleting this message',
    );
    final tile = find.byWidgetPredicate(
      (widget) => widget is RoomMessageTile && widget.message.id == message.id,
    );
    final body = find.descendant(
      of: tile,
      matching: find.byType(RoomMessageTextBody),
    );
    final l10n = L10n.of(tester.element(tile))!;
    final dialog = find.byType(TenturaConfirmDialog);

    Future<void> openDeleteDialog() async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(body));
      final more = find.descendant(
        of: tile,
        matching: find.widgetWithIcon(IconButton, Icons.more_horiz),
      );
      await pumpUntilVisible(tester, more);
      await tester.tap(more);
      await mouse.removePointer();
      final delete = find.widgetWithText(
        ListTile,
        l10n.beaconRoomActionDeleteMessage,
      );
      await pumpUntilVisible(tester, delete);
      await tapAndSettle(tester, delete);
      await pumpUntilVisible(tester, dialog);
    }

    await openDeleteDialog();
    await tapAndSettle(
      tester,
      find.descendant(of: dialog, matching: find.byType(TextButton)),
    );
    expect(body, findsOneWidget);
    await openDeleteDialog();
    await tapAndSettle(
      tester,
      find.descendant(of: dialog, matching: find.byType(FilledButton)),
    );
    await pumpUntil(
      tester,
      () => !finderHasMatch(body),
      label: 'deleted discussion message',
    );
  });

  testWidgets('title-less confirmation exposes its label in Chrome', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      const label = 'Confirm permanent deletion';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => TenturaConfirmDialog.show(
                  context: context,
                  semanticLabel: label,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tapAndSettle(tester, find.text('Open'));
      final named = find.bySemanticsLabel(label);
      await pumpUntilVisible(tester, named);
      final node = tester.getSemantics(named);
      final element = web.document.getElementById(
        'flt-semantic-node-${node.id}',
      );
      expect(element?.getAttribute('aria-label'), label);
    } finally {
      semantics.dispose();
    }
  });
}
