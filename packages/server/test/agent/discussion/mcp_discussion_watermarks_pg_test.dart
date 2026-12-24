@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';

import '../mcp/mcp_people_read_pg_fixture.dart';
import 'mcp_discussion_actions_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

// The General room's peer read watermarks ("seen by") over MCP equal the
// app's BeaconRoomReadWatermarks for the same viewer, and only room members
// get them.

Future<void> main() => DiscussionPgFixture.register('discussion_watermarks', (
  fixture,
) {
  late String peer;

  setUp(() async {
    final room = fixture();
    peer = await room.people.createUser('Jo Patel');
    await room.admitMember(peer);
    await room.humanMessage('I have the keys.', other: true);
    for (final user in [room.organizer, peer]) {
      await room.app.markThreadSeen(
        beaconId: room.request,
        userId: user,
        threadId: 'general',
      );
    }
  });

  test('a room member reads the same watermarks the app shows', () async {
    final room = fixture();
    final app = await room.app.listMainRoomReadWatermarks(
      beaconId: room.request,
      userId: room.caller,
    );
    expect(app.map((w) => w.userId), containsAll([room.organizer, peer]));

    final items = jsonRows(readToolOutput(await room.watermarks())['items']);

    expect(
      {
        for (final item in items)
          item['userId']! as String: DateTime.parse(
            item['lastSeenAt']! as String,
          ).toUtc(),
      },
      {for (final w in app) w.userId: w.lastSeenAt.toUtc()},
    );
  });

  test('a caller outside the room gets no watermarks', () async {
    final room = fixture();
    final other = await room.otherRequest(callerAdmitted: false);
    await room.app.markThreadSeen(
      beaconId: other.request,
      userId: room.organizer,
      threadId: 'general',
    );

    final response = await room.watermarks(requestId: other.request);

    expectReadRefused(response);
    expect(response.body, isNot(contains(room.organizer)));
    // The same grant reads watermarks of a room the caller is in.
    readToolOutput(await room.watermarks());
  });

  test('a caller whose admission was revoked gets no watermarks', () async {
    final room = fixture();
    readToolOutput(await room.watermarks());
    await room.mcp.oauth.query(
      '''
UPDATE public.beacon_participant SET room_access = @left
WHERE beacon_id = @id AND user_id = @user
''',
      {'left': RoomAccessBits.left, 'id': room.request, 'user': room.caller},
    );

    final response = await room.watermarks();

    expectReadRefused(response);
    expect(response.body, isNot(contains(peer)));
  });
});
