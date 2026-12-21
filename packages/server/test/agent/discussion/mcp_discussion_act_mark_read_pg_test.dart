@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_discussion_act_pg_fixture.dart';
import 'mcp_discussion_actions_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

Future<void> main() => DiscussionPgFixture.register(
  'discussion_read_receipts',
  (
    fixture,
  ) {
    test(
      'reading history, one message or watermarks never marks anything seen',
      () async {
        final room = fixture();
        final lobby = await room.openQuestions();
        await room.mcp.oauth.query(
          '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@id, @author, @recipient)
''',
          {
            'id': room.request,
            'author': room.organizer,
            'recipient': room.caller,
          },
        );
        final message = await room.humanMessage(
          'I have the keys.',
          other: true,
        );
        final question = await room.organizerQuestion(lobby, 'Which door?');
        final seen = await room.seenRows(room.caller);
        final lastSeen = await room.mainRoomLastSeen(room.caller);
        final unread = await room.unread(room.caller);
        expect(unread.discussion, greaterThan(0));
        expect(unread.questions, greaterThan(0));

        for (final (scope, id) in [
          ('discussion', null),
          ('discussion', message),
          ('questions', null),
          ('questions', question),
        ]) {
          final what = 'reading $scope ${id ?? 'history'}';
          readToolOutput(await room.readResponse(scope: scope, messageId: id));
          expect(
            await room.seenRows(room.caller),
            seen,
            reason: '$what marked it seen',
          );
          expect(
            await room.unread(room.caller),
            unread,
            reason: '$what changed the unread count',
          );
        }
        readToolOutput(await room.watermarks());
        expect(await room.seenRows(room.caller), seen);
        expect(await room.mainRoomLastSeen(room.caller), lastSeen);
        expect(await room.unread(room.caller), unread);

        // Only the explicit action moves the caller's watermark, and to the
        // same seenAt the app's MarkThreadSeen gives this caller.
        final result = expectApplied(
          await room.act('mark_read', 'read-after-reading'),
        );
        final output = requireJsonMap(result['structuredContent']);
        final mcpSeen = DateTime.parse(output['seen_at']! as String);
        expect(await room.mainRoomLastSeen(room.caller), mcpSeen);
        expect(await room.mainRoomLastSeen(room.caller), isNot(lastSeen));
        expect(
          await room.unread(room.caller),
          (discussion: 0, questions: unread.questions),
        );

        final appResult = await room.app.markThreadSeen(
          beaconId: room.request,
          userId: room.caller,
          threadId: 'general',
        );
        expect(DateTime.parse(appResult['seenAt']! as String), mcpSeen);
        expect(await room.mainRoomLastSeen(room.caller), mcpSeen);
      },
    );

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
