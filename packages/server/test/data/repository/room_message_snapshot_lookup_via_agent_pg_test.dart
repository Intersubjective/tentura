@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/room_message_snapshot_lookup_port.dart';

import '../../agent/discussion/mcp_discussion_pg_fixture.dart';
import '../../api/controllers/websocket/websocket_realtime_protocol_test.dart'
    show roomInsertPaintFrame;

Future<void> main() => DiscussionPgFixture.register('discussion_paint', (
  fixture,
) {
  test(
    'live inserts distinguish an assistant post from a human post by the same author',
    () async {
      final room = fixture();
      final humanId = await room.humanMessage('I have the keys.');
      final assistantId = postedId(await room.post('arrival', 'On my way.'));
      expect(assistantId, isNot(humanId));
      final lookup = getIt<RoomMessageSnapshotLookupPort>();
      final actual = <String, ({bool snapshot, Object? wire})>{};

      for (final id in [humanId, assistantId]) {
        final snapshot = await lookup.findEligibleInsert(
          messageId: id,
          beaconId: room.request,
        );
        expect(
          snapshot,
          isNotNull,
          reason: 'post $id must be eligible for paint',
        );
        expect(snapshot!.id, id);
        expect(snapshot.authorId, room.caller);
        final paint = await roomInsertPaintFrame(
          lookup: lookup,
          beaconId: room.request,
          messageId: id,
          authorId: room.caller,
          recipientId: room.organizer,
        );
        expect(paint['body'], snapshot.body);
        actual[id] = (
          snapshot: snapshot.viaAgent,
          wire: paint['viaAgent'],
        );
      }

      expect(actual, {
        humanId: (snapshot: false, wire: false), // Persisted app post.
        assistantId: (snapshot: true, wire: true), // Persisted MCP post.
      });
    },
  );
});
