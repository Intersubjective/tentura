@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'mcp_discussion_actions_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

Future<void> main() => DiscussionPgFixture.register('discussion_edit', (
  fixture,
) {
  test(
    'an assistant edit marks the caller’s human message without replacing it',
    () async {
      final room = fixture();
      final id = await room.humanMessage('Meet at noon.');
      final before = (await room.messages()).single;
      expect(before['edited_at'], isNull);
      expect(before['via_agent'], isFalse);
      expect(before['via_agent_grant_id'], isNull);
      const update = 'Meet at one.';
      expect(
        postedId(await room.post('change-time', update, messageId: id)),
        id,
      );
      final row = (await room.messages()).single;
      expect(row['id'], id);
      expect(row['body'], update);
      expect(row['edited_at'], isNotNull);
      expect(
        (viaAgent: row['via_agent'], grant: row['via_agent_grant_id']),
        (viaAgent: true, grant: room.data.grant.id),
      );
    },
  );

  test('editing an assistant post keeps its marker and grant', () async {
    final room = fixture();
    final grant = room.data.grant.id;
    final id = postedId(await room.post('arrival', 'Arriving at noon.'));
    final before = (await room.messages()).single;
    expect(before['via_agent'], isTrue);
    expect(before['via_agent_grant_id'], grant);

    const update = 'Arriving at one.';
    expect(
      postedId(await room.post('arrival-edit', update, messageId: id)),
      id,
    );
    final row = (await room.messages()).single;
    expect(row['id'], id);
    expect(row['body'], update);
    expect(row['via_agent'], isTrue);
    expect(row['via_agent_grant_id'], grant);
  });

  test(
    'an assistant edit shows the same editedAt in the assistant read and the app list',
    () async {
      final room = fixture();
      final id = await room.humanMessage('Meet at noon.');
      expect(messageItem(await room.readItems(), id)['editedAt'], isNull);

      postedId(await room.post('change-time', 'Meet at one.', messageId: id));

      final appRow = messageItem(await room.appMessages(room.caller), id);
      expect(appRow['body'], 'Meet at one.');
      expect(appRow['editedAt'], isA<String>());
      expect(
        messageItem(await room.readItems(), id),
        containsPair('editedAt', appRow['editedAt']),
      );
    },
  );

  test('a member cannot edit another member’s message', () async {
    final room = fixture();
    final id = await room.humanMessage('Meet at noon.', other: true);
    final before = Map<String, Object?>.unmodifiable(
      (await room.messages()).single,
    );
    expect(before['id'], id);
    expect(before['via_agent'], isFalse);
    expect(before['via_agent_grant_id'], isNull);
    expectWriteDenied(
      await room.post('change-time', 'Meet at one.', messageId: id),
    );
    final after = (await room.messages()).single;
    expect(after['via_agent'], isFalse);
    expect(after['via_agent_grant_id'], isNull);
    expect(after, before);
  });
});
