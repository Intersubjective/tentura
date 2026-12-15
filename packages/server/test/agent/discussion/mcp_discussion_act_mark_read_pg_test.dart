@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_discussion_act_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

Future<void> main() => DiscussionPgFixture.register(
  'discussion_read_receipts',
  (
    fixture,
  ) {
    test('mark read returns the same advanced watermark as the app', () async {
      final room = fixture();
      final appMember = await PeopleReadPgFixture(
        room.mcp,
      ).createUser('Jo Patel');
      await room.admitMember(appMember);
      final app = getIt<BeaconRoomCase>();
      final oldId = await room.humanMessage('I have the keys.', other: true);
      final old =
          (await room.messages()).singleWhere(
                (row) => row['id'] == oldId,
              )['created_at']!
              as DateTime;
      for (final user in [room.caller, appMember]) {
        await app.markThreadSeen(
          beaconId: room.request,
          userId: user,
          threadId: 'general',
        );
        expect(await room.mainRoomLastSeen(user), old);
      }

      final newestId = await room.humanMessage(
        'The door is open.',
        other: true,
      );
      final newest =
          (await room.messages()).singleWhere(
                (row) => row['id'] == newestId,
              )['created_at']!
              as DateTime;
      expect(newest.isAfter(old), isTrue);
      expect(await room.mainRoomLastSeen(room.caller), old);

      final appResult = await app.markThreadSeen(
        beaconId: room.request,
        userId: appMember,
        threadId: 'general',
      );
      final appSeen = await room.mainRoomLastSeen(appMember);
      expect(appSeen, newest);
      expect(DateTime.parse(appResult['seenAt']! as String), newest);

      final result = expectApplied(
        await room.act('mark_read', 'read-discussion'),
      );
      final output = requireJsonMap(result['structuredContent']);
      expect(output['seen_at'], isA<String>());
      final seen = await room.mainRoomLastSeen(room.caller);
      expect(seen, appSeen);
      expect(DateTime.tryParse(output['seen_at']! as String), seen);
    });
  },
);
