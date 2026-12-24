import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_room_body.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';

import '../../support/phone_surface.dart';
import 'support/room_send_harness.dart';

void main() {
  const hosts = {
    'Request Discussion': RoomCapabilities.request(),
    'Post replies': RoomCapabilities.post(),
  };
  for (final MapEntry(key: host, value: capabilities) in hosts.entries) {
    testWidgets('$host has one editor and Send, both in the shared composer', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final session = RoomSendHarness(RecordingRoomSendRepository());
      await session.register();
      final room = session.newRoom(capabilities: capabilities);
      addTearDown(room.close);
      await session.mount(tester, room);

      final body = find.byType(BeaconRoomBody);
      expect(body, findsOneWidget);
      final composer = find.descendant(
        of: body,
        matching: find.byType(BeaconRoomComposer, skipOffstage: false),
        skipOffstage: false,
      );
      expect(composer, findsOneWidget);

      // Don't let a host-specific editor hide alongside the shared one. Every
      // message input and Send in the room must come from this composer.
      final editor = find.byType(EditableText, skipOffstage: false);
      final send = find.byKey(
        TestIds.key(TestIds.roomMessageSend),
        skipOffstage: false,
      );
      for (final control in [editor, send]) {
        expect(
          find.descendant(of: body, matching: control, skipOffstage: false),
          findsOneWidget,
        );
        expect(
          find.descendant(of: composer, matching: control),
          findsOneWidget,
        );
      }

      final attach = find.descendant(
        of: composer,
        matching: find.byTooltip(sendTestCopy.beaconRoomAttachMenuTooltip),
      );
      expect(attach.hitTestable(), findsOneWidget);
      await tester.tap(attach);
      final paste = find.text(sendTestCopy.beaconRoomAttachPasteImage);
      await pumpUntilSendState(
        tester,
        () => paste.hitTestable().evaluate().isNotEmpty,
      );
      expect(paste.hitTestable(), findsOneWidget);
    });
  }
}
