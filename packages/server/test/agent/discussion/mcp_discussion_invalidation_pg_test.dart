@Tags(['pg'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../support/pg_notification_recorder.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_discussion_actions_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

// An open app view refreshes from the entity_changes hints its websocket
// receives. Each MCP conversation write must hint another room member
// exactly as the app's own mutation does for the same change.

Future<void> main() => DiscussionPgFixture.register('discussion_invalidation', (
  fixture,
) {
  late String observer;
  late PgNotificationRecorder recorder;

  setUp(() async {
    final room = fixture();
    observer = await room.people.createUser('Jo Patel');
    await room.admitMember(observer);
    // The fixture's disposable database, where the writes under test land.
    final target = room.mcp.oauth.target;
    final listener = await Connection.open(
      target.databaseEnv.pgEndpoint,
      settings: target.databaseEnv.pgEndpointSettings,
    );
    addTearDown(listener.close);
    await listener.execute('LISTEN entity_changes');
    recorder = PgNotificationRecorder(listener.channels['entity_changes']);
    addTearDown(recorder.cancel);
  });

  Future<void> barrier(String token) => fixture().mcp.oauth.query(
    "SELECT pg_notify('entity_changes', @payload)",
    {
      'payload': jsonEncode({'entity': 'barrier', 'id': token}),
    },
  );

  /// Every entity_changes payload about [request] that reaches the observer
  /// while [write] runs, in full. Values that legitimately differ between two
  /// equivalent writes are masked: the Request id, the message id [write]
  /// returns (the one it created or changed), other message ids (as
  /// `<other-message>`), and timestamps. Recipient lists
  /// are sorted. The actor is checked apart (see below). Everything else
  /// (entity, event, recipients, extra fields) is kept,
  /// so two writes compare equal only when they notify the same thing.
  Future<List<String>> changes(
    String request,
    Future<String?> Function() write,
  ) async {
    await recorder.drain(sendBarrier: barrier);
    final touched = await write();
    await recorder.flush(sendBarrier: barrier);
    Object? mask(Object? value) => switch (value) {
      final String s when s == request => '<request>',
      final String s when touched != null && s == touched => '<message>',
      final String s when DateTime.tryParse(s) != null && s.contains('T') =>
        '<time>',
      final Map<String, dynamic> m => {
        for (final key in m.keys.toList()..sort())
          key: switch (m[key]) {
            // A message the write created on the side (a system line).
            final String id when key == 'message_id' && id != touched =>
              '<other-message>',
            final v => mask(v),
          },
      },
      final List<dynamic> l => [for (final e in l) mask(e)],
      _ => value,
    };
    final observed = [
      for (final message in recorder.messages)
        if (message['id'] == request &&
            (message['user_ids'] as List<dynamic>).contains(observer))
          message,
    ];
    // The actor is metadata the router forwards; the app's RoomMessageEdit
    // resolver does not set it, so it is compared on its own: when present
    // it must name the writer, never someone else.
    for (final message in observed) {
      expect(
        message['actor_user_id'],
        anyOf(isNull, fixture().caller),
        reason: '$message',
      );
    }
    return [
      for (final message in observed)
        jsonEncode(
          mask({
            for (final MapEntry(:key, :value) in message.entries)
              if (key != 'actor_user_id') key: value,
            'user_ids': [...(message['user_ids'] as List<dynamic>)]..sort(),
          }),
        ),
    ]..sort();
  }

  /// The `entity:event` labels of [payloads].
  Set<String> kinds(List<String> payloads) => {
    for (final p in payloads)
      if (jsonDecode(p) case {'entity': final e, 'event': final v}) '$e:$v',
  };

  test(
    'a new message notifies the same room_message insert as the app send',
    () async {
      final room = fixture();
      final app = await changes(
        room.request,
        () async =>
            (await room.app.createMessage(
                  beaconId: room.request,
                  userId: room.caller,
                  body: 'I can drive.',
                ))['id']
                as String?,
      );
      expect(kinds(app), contains('room_message:insert'));

      final mcp = await changes(
        room.request,
        () async => postedId(await room.write('send', 'I can cook.')),
      );
      expect(mcp, app);
    },
  );

  test(
    'a reply notifies the same room_message insert as the app send',
    () async {
      final room = fixture();
      final parent = await room.humanMessage('Keys?', other: true);
      final app = await changes(
        room.request,
        () async =>
            (await room.app.createMessage(
                  beaconId: room.request,
                  userId: room.caller,
                  body: 'Here.',
                  replyToMessageId: parent,
                ))['id']
                as String?,
      );
      expect(kinds(app), contains('room_message:insert'));

      final mcp = await changes(
        room.request,
        () async =>
            postedId(await room.write('reply', 'Here.', replyTo: parent)),
      );
      expect(mcp, app);
    },
  );

  test(
    'an edit notifies the same room_message update as the app edit',
    () async {
      final room = fixture();
      final first = await room.humanMessage('Meet at noon.');
      final second = await room.humanMessage('Bring water.');
      final app = await changes(room.request, () async {
        await room.app.editMessage(
          beaconId: room.request,
          messageId: first,
          userId: room.caller,
          newBody: 'Meet at one.',
        );
        return first;
      });
      expect(kinds(app), contains('room_message:update'));

      final mcp = await changes(
        room.request,
        () async => postedId(
          await room.post('edit', 'Bring juice.', messageId: second),
        ),
      );
      expect(mcp, app);
    },
  );

  test(
    'a delete notifies the same room_message delete as the app delete',
    () async {
      final room = fixture();
      final first = await room.humanMessage('I can drive.');
      final second = await room.humanMessage('I can cook.');
      final app = await changes(room.request, () async {
        await room.app.deleteMessage(
          beaconId: room.request,
          userId: room.caller,
          messageId: first,
        );
        return first;
      });
      expect(kinds(app), contains('room_message:delete'));

      final args = {'request_id': room.request, 'message_id': second};
      final pending = expectConfirmationRequired(
        await room.data.call('tentura_discussion_delete', 'remove', args),
      );
      final mcp = await changes(room.request, () async {
        expectApplied(
          await room.data.call(
            'tentura_discussion_delete',
            pending,
            args,
            confirm: true,
          ),
        );
        return second;
      });
      expect(mcp, app);
    },
  );

  test('a reaction notifies the same changes as the app reaction', () async {
    final room = fixture();
    final first = await room.humanMessage('Keys?', other: true);
    final second = await room.humanMessage('Door?', other: true);
    final app = await changes(room.request, () async {
      await room.app.reactionToggle(
        beaconId: room.request,
        messageId: first,
        userId: room.caller,
        emoji: '👍',
      );
      return first;
    });
    expect(app, isNotEmpty);

    final mcp = await changes(room.request, () async {
      expectApplied(await room.react('react', second));
      return second;
    });
    expect(mcp, app);
  });

  test(
    'marking done notifies the same room_message update as the app',
    () async {
      final room = fixture();
      final first = await room.humanMessage('Van booked.', other: true);
      final second = await room.humanMessage('Hall booked.', other: true);
      final app = await changes(room.request, () async {
        await room.app.roomMessageMarkSemanticDone(
          beaconId: room.request,
          userId: room.caller,
          messageId: first,
        );
        return first;
      });
      expect(kinds(app), contains('room_message:update'));

      final mcp = await changes(room.request, () async {
        expectApplied(await room.semanticDone('done', second));
        return second;
      });
      expect(mcp, app);
    },
  );

  test(
    'a now line update notifies the same room change as the app update',
    () async {
      final room = fixture();
      // Two Requests the caller authored, each getting its first next step.
      final viaApp = await room.people.createRequest(room.caller, 'Fix fence');
      final viaMcp = await room.people.createRequest(room.caller, 'Fix gate');
      for (final request in [viaApp, viaMcp]) {
        await room.admitIn(request, observer);
      }
      final app = await changes(viaApp, () async {
        await room.app.updateRoomNowLine(
          beaconId: viaApp,
          userId: room.caller,
          text: 'Buy nails',
          baseRevision: 0,
        );
        return null;
      });
      expect(app, isNotEmpty);

      final mcp = await changes(viaMcp, () async {
        expectApplied(
          await room.nowLine('now-line', 'Buy nails', 0, requestId: viaMcp),
        );
        return null;
      });
      expect(mcp, app);
    },
  );
});
