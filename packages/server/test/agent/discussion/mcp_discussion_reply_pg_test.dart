@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_people_read_pg_fixture.dart' show JsonObject;
import 'mcp_discussion_actions_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

Future<void> main() => DiscussionPgFixture.register('discussion_reply', (
  fixture,
) {
  test(
    'a reply links to its parent in the assistant read and the app list',
    () async {
      final room = fixture();
      final parent = await room.humanMessage('Who has the keys?', other: true);

      final reply = postedId(
        await room.write('answer-keys', 'I have them.', replyTo: parent),
      );

      final item = messageItem(await room.readItems(), reply);
      expect(
        item['replyTo'],
        allOf(
          isA<JsonObject>(),
          containsPair('messageId', parent),
          containsPair('authorId', room.organizer),
        ),
      );
      final appRow = messageItem(await room.appMessages(room.caller), reply);
      expect(appRow['replyToMessageId'], parent);
      expect(appRow['replyToAuthorId'], room.organizer);
    },
  );

  test(
    'retrying a reply returns the same message and stores one row',
    () async {
      final room = fixture();
      final parent = await room.humanMessage('Who has the keys?', other: true);
      final before = await room.messages();

      final first = postedId(
        await room.write('answer-keys', 'I have them.', replyTo: parent),
      );
      final retry = postedId(
        await room.write('answer-keys', 'I have them.', replyTo: parent),
      );

      expect(retry, first);
      final rows = await room.messages();
      expect(rows, hasLength(before.length + 1));
      final row = rows.singleWhere((r) => r['id'] == first);
      expect(row['reply_to_message_id'], parent);
      expect(row['author_id'], room.caller);
    },
  );
});
