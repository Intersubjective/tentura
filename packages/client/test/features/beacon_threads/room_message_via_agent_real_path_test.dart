import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_room_body.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';

import 'support/room_hint_wire_harness.dart';
import 'support/room_message_provenance_wire.dart';
import 'support/wire_room_widget.dart';

Finder _tile(String messageId) => find.byWidgetPredicate(
  (widget) => widget is RoomMessageTile && widget.message.id == messageId,
);

void main() {
  testWidgets(
    'the discussion marks only the assistant-posted message from history',
    (
      tester,
    ) async {
      final server = RoomHintWireServer()
        ..messageRows = [assistantMessageRow(), manualMessageRow()];
      await pumpWireRoom(tester, server, locale: const Locale('en'));

      expect(find.byType(BeaconRoomBody), findsOneWidget);
      final label = messageMetaText(assistantLabelEn);
      final assistant = _tile(assistantMessageId);
      final manual = _tile(manualMessageId);
      expect(assistant, findsOneWidget);
      expect(manual, findsOneWidget);
      expect(find.descendant(of: manual, matching: label), findsNothing);
      expect(find.descendant(of: assistant, matching: label), findsOneWidget);
      expect(label, findsOneWidget);
    },
  );
}
