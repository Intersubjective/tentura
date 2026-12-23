@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/room_baton_case.dart';

import '../requests/mcp_activity_fixture.dart';

Future<void> main() => registerGrantTests('activity_state', (fixture) {
  test(
    'only Discussion readers can page past children to open a Baton and Poll',
    () async {
      final room = await PlanRoom.create(fixture());
      final child = await room.child(1, recipient: room.helper);
      final baton = await getIt<RoomBatonCase>().create(
        actorId: room.author,
        beaconId: room.id,
        text: 'Can you help?',
        candidates: [(userId: room.helper, tier: 1)],
      );
      final poll = await getIt<BeaconRoomCase>().createPoll(
        beaconId: room.id,
        userId: room.author,
        question: 'When?',
        variants: ['Now', 'Later'],
      );
      final pollId =
          (jsonDecode(poll['pollDataJson']! as String) as JsonObject)['id'];
      await ageEvents(room.api, room.id);
      for (final discussion in [true, false]) {
        final member = await room.viewer(room.helper, discussion: discussion);
        final attention = await member.read(attentionTool);
        final asked = jsonRows(
          attention['changes'],
        ).singleWhere((r) => r['kind'] == 'batonAsked');
        expect(asked['obligation'], false);
        expect(
          asked,
          containsPair(
            'target',
            discussion ? destination(room.id, 'baton', baton.messageId) : null,
          ),
        );
        expect(
          jsonRows(attention['outstanding']).map((r) => r['kind']),
          isNot(contains('batonAsked')),
        );
        final first = await member.section(room.id, 'links', limit: 1);
        expect(
          items(first).single,
          allOf(containsPair('kind', 'child'), containsPair('id', child)),
        );
        if (!discussion) {
          expect(first, containsPair('nextCursor', null));
          expect(await member.section(room.id, 'links'), first);
          continue;
        }
        final rest = await member.section(
          room.id,
          'links',
          cursor: first['nextCursor']! as String,
        );
        expect(rest, containsPair('nextCursor', null));
        expect(
          items(rest),
          unorderedEquals([
            allOf(
              containsPair('kind', 'baton'),
              containsPair('messageId', baton.messageId),
            ),
            allOf(
              containsPair('kind', 'poll'),
              containsPair('messageId', poll['id']),
              containsPair('pollId', pollId),
            ),
          ]),
        );
        for (final link in items(rest)) {
          final message = items(
            await member.read('tentura_discussion_read', {
              'request_id': room.id,
              'scope': 'discussion',
              'message_id': link['messageId'],
            }),
          ).single;
          expect(message['id'], link['messageId']);
          expect(
            message[link['kind']],
            containsPair('id', link['kind'] == 'poll' ? pollId : baton.id),
          );
        }
      }
    },
  );
});
