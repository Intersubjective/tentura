import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/one_node_button.dart';

import '../../support/phone_surface.dart';
import 'support/room_hint_wire_harness.dart';
import 'support/room_send_harness.dart';
import 'support/room_send_wire.dart';

void main() {
  const hosts = {
    'Request Discussion': RoomCapabilities.request(),
    'Post replies': RoomCapabilities.post(),
  };
  for (final MapEntry(key: host, value: capabilities) in hosts.entries) {
    testWidgets(
      '$host sends all 4000 trimmed graphemes without changing the body',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        final server = RoomSendWire();
        await server.run(tester, (repo) async {
          final session = RoomSendHarness(repo);
          await session.register(userId: roomHintWireViewerId);
          final room = session.newRoom(capabilities: capabilities);
          try {
            await session.mount(tester, room);
            final body = '${'x' * 3997}e\u0301🇺🇦👨‍👩‍👧‍👦 ';
            await tester.enterText(sendComposerField, body);
            await tester.pump();
            expect(sendComposerText(tester), body);
            final count = inSendComposer(
              find.text('4000/4000'),
            ).evaluate().length;

            final send = find.byKey(TestIds.key(TestIds.roomMessageSend));
            expect(send.hitTestable(), findsOneWidget);
            final sendAction = inSendComposer(
              find.byWidgetPredicate(
                (widget) =>
                    widget is OneNodeButton &&
                    widget.identifier == TestIds.roomMessageSend,
              ),
            );
            final action = tester.widget<OneNodeButton>(sendAction);
            expect(
              action.enabled,
              isTrue,
              reason: '4000 trimmed graphemes can be sent',
            );
            expect(action.onTap, isNotNull);
            await tester.tap(send);
            await pumpUntilSendState(
              tester,
              () => server.committedIds.isNotEmpty,
            );
            expect(server.committedIds, [sentOnWireId]);
            final delivered = find.byWidgetPredicate(
              (widget) =>
                  widget is RoomMessageTile &&
                  widget.message.id == sentOnWireId,
            );
            await pumpUntilSendState(
              tester,
              () => delivered.evaluate().length == 1,
            );
            expect(delivered, findsOneWidget);
            expect(
              tester.widget<RoomMessageTile>(delivered).message.body.trim(),
              body.trim(),
              reason: 'the reply displays the full message content',
            );
            expect(server.writes.single.variables['body'], body);
            expect(
              count,
              1,
              reason: 'the counter was visible before tapping Send',
            );
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await room.close();
          }
        });
      },
    );
  }
}
