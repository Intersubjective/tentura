@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';

import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_discussion_actions_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

Future<void>
main() => DiscussionPgFixture.register('discussion_semantic_done', (
  fixture,
) {
  Future<List<Map<String, Object?>>> doneEvents(String message) async {
    final rows = await fixture().mcp.oauth.query(
      '''
SELECT actor_id, source_message_id FROM public.beacon_activity_event
WHERE beacon_id = @id AND type = @type AND source_message_id = @message
''',
      {
        'id': fixture().request,
        'type': BeaconActivityEventTypeBits.doneMarked,
        'message': message,
      },
    );
    return [for (final row in rows) row.toColumnMap()];
  }

  Future<Object?> marker(String message) async =>
      (await fixture().messages()).singleWhere(
        (row) => row['id'] == message,
      )['semantic_marker'];

  test(
    'marking a Discussion message done sets its marker and one room event by the caller',
    () async {
      final room = fixture();
      final message = await room.humanMessage(
        'The van is booked.',
        other: true,
      );
      expect(await marker(message), isNot(BeaconRoomSemanticMarker.done));
      expect(await doneEvents(message), isEmpty);

      expectApplied(await room.semanticDone('mark-van-done', message));

      expect(await marker(message), BeaconRoomSemanticMarker.done);
      expect(await doneEvents(message), [
        {'actor_id': room.caller, 'source_message_id': message},
      ]);
      final appRow = messageItem(await room.appMessages(room.caller), message);
      expect(appRow['semanticMarker'], BeaconRoomSemanticMarker.done);
    },
  );

  test(
    'marking a Questions message done is refused and writes nothing',
    () async {
      final room = fixture();
      final lobby = await room.openQuestions();
      final question = await room.organizerQuestion(lobby, 'Which door?');
      final before = await room.writeCounts();

      expect(
        refusalOf(await room.semanticDone('mark-question', question)),
        isNotNull,
      );

      expect(await room.writeCounts(), before);
      expect(await doneEvents(question), isEmpty);
      // The same caller may mark a Discussion message done.
      final message = await room.humanMessage(
        'The van is booked.',
        other: true,
      );
      expectApplied(await room.semanticDone('mark-van-done', message));
    },
  );
});
