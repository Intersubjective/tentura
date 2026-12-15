import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/one_node_button.dart';

import '../../support/phone_surface.dart';
import 'support/room_send_harness.dart';

void main() {
  const hosts = {
    'Request Discussion': RoomCapabilities.request(),
    'Post replies': RoomCapabilities.post(),
  };
  for (final MapEntry(key: host, value: capabilities) in hosts.entries) {
    testWidgets('$host retains the draft in its controller through expiry', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final server = RecordingRoomSendRepository();
      final session = RoomSendHarness(server);
      await session.register();
      final room = session.newRoom(capabilities: capabilities);
      addTearDown(room.close);
      await session.mount(tester, room);
      final draft = '${'я' * 3197}e\u0301🇺🇦👨‍👩‍👧‍👦';
      await tester.enterText(sendComposerField, draft);
      await tester.pump();
      final controller = tester
          .widget<TextField>(sendComposerField)
          .controller!;
      expect(controller.text, draft);

      room.syncBeaconExpired(true);
      await pumpSendFrames(tester);
      expect(room.state.canWriteDiscussion, isFalse);
      // Check the controller that held the user's draft even if the host
      // hides the field during expiry. Reopening must not mask a clear here.
      expect(controller.text, draft);
      expect(
        inSendComposer(
          find.byWidgetPredicate(
            (widget) =>
                widget is OneNodeButton &&
                widget.identifier == TestIds.roomMessageSend &&
                widget.onTap != null,
          ),
        ),
        findsNothing,
      );
      expect(server.requests, isEmpty);

      room.syncBeaconExpired(false);
      await pumpSendFrames(tester);
      expect(room.state.canWriteDiscussion, isTrue);
      expect(sendComposerField, findsOneWidget);
      expect(sendComposerText(tester), draft);
      expect(server.requests, isEmpty);
      expect(
        inSendComposer(find.text('3200/4000')),
        findsOneWidget,
        reason:
            'the reopened composer counts the retained draft without retyping it',
      );
    });
  }
}
