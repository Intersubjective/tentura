@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_people_read_pg_fixture.dart';
import 'mcp_discussion_actions_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

const _name = 'Lee Morgan';
const _body = 'Thanks @$_name, can you bring the van?';
const _offset = 7;
const _length = _name.length + 1;

Future<void> main() => DiscussionPgFixture.register('discussion_mention', (
  fixture,
) {
  late String member;

  setUp(() async {
    member = await fixture().people.createUser(_name);
  });

  /// The roomMention attention rows [userId] holds for [messageId].
  Future<int> mentionAlerts(String messageId, String userId) async {
    final rows = await fixture().mcp.oauth.query(
      '''
SELECT count(*)::int FROM public.notification_outbox
WHERE account_id = @user AND kind = 'roomMention'
  AND source_event_key = 'room_mention:' || @message
''',
      {'user': userId, 'message': messageId},
    );
    return rows.single.single! as int;
  }

  McpMention mentionOf(String userId) =>
      (userId: userId, offset: _offset, length: _length);

  test(
    'an explicit mention of an admitted member is stored and alerts them as the app does',
    () async {
      final room = fixture();
      await room.admitMember(member);
      // The app's own send with the same explicit mention, for comparison.
      final appId =
          (await room.app.createMessage(
                beaconId: room.request,
                userId: room.caller,
                body: _body,
                explicitMentionUserIds: [member],
                explicitMentionOffsets: [_offset],
                explicitMentionLengths: [_length],
              ))['id']!
              as String;
      final appAlerts = await mentionAlerts(appId, member);
      expect(appAlerts, greaterThan(0), reason: 'the app alerts the member');

      final id = postedId(
        await room.write('ask-van', _body, mentions: [mentionOf(member)]),
      );

      final item = messageItem(await room.readItems(), id);
      expect(item['mentions'], [member]);
      expect(item['mentionSpans'], [
        {'userId': member, 'offset': _offset, 'length': _length},
      ]);
      final appRow = messageItem(await room.appMessages(room.caller), id);
      expect(item['mentionSpans'], appMentionSpans(appRow));
      expect(await mentionAlerts(id, member), appAlerts);
    },
  );

  test(
    'an explicit mention of a user outside the room is dropped and alerts nobody',
    () async {
      final room = fixture();
      final id = postedId(
        await room.write('ask-van', _body, mentions: [mentionOf(member)]),
      );

      final item = messageItem(await room.readItems(), id);
      expect(item['mentions'], isNot(contains(member)));
      expect(item['mentionSpans'], isEmpty);
      final row = (await room.messages()).singleWhere((r) => r['id'] == id);
      expect(row['mentions'], isNot(contains(member)));
      expect(await mentionAlerts(id, member), 0);
    },
  );

  test(
    'editing with an explicit mention adds it and alerts the member',
    () async {
      final room = fixture();
      await room.admitMember(member);
      final id = postedId(
        await room.write('ask-van', 'Can someone bring the van?'),
      );
      expect(messageItem(await room.readItems(), id)['mentions'], isEmpty);

      expect(
        postedId(
          await room.write(
            'ask-van-edit',
            _body,
            messageId: id,
            mentions: [mentionOf(member)],
          ),
        ),
        id,
      );

      final item = messageItem(await room.readItems(), id);
      expect(item['mentions'], [member]);
      expect(item['mentionSpans'], [
        {'userId': member, 'offset': _offset, 'length': _length},
      ]);
      final row = (await room.messages()).singleWhere((r) => r['id'] == id);
      expect(row['edited_at'], isNotNull);
    },
  );

  test(
    'editing without mentions keeps the explicit mentions already stored',
    () async {
      final room = fixture();
      await room.admitMember(member);
      final id = postedId(
        await room.write('ask-van', _body, mentions: [mentionOf(member)]),
      );
      final spans = messageItem(await room.readItems(), id)['mentionSpans'];
      expect(spans, isNotEmpty);

      postedId(
        await room.write(
          'ask-van-edit',
          'Thanks @$_name, can you bring the truck?',
          messageId: id,
        ),
      );

      final item = messageItem(await room.readItems(), id);
      expect(item['mentions'], [member]);
      expect(item['mentionSpans'], spans);
    },
  );

  test(
    'editing with an explicit mention of a user outside the room drops it',
    () async {
      final room = fixture();
      final id = postedId(
        await room.write('ask-van', 'Can someone bring the van?'),
      );

      postedId(
        await room.write(
          'ask-van-edit',
          _body,
          messageId: id,
          mentions: [mentionOf(member)],
        ),
      );

      final item = messageItem(await room.readItems(), id);
      expect(item['body'], containsPair('text', _body));
      expect(item['mentions'], isNot(contains(member)));
      expect(item['mentionSpans'], isEmpty);
      expect(await mentionAlerts(id, member), 0);
    },
  );

  group('in Questions', () {
    const organizerName = 'Anna Kim';
    const organizerBody = 'Thanks @$organizerName, which door?';
    const outsiderBody = 'Thanks @$_name, which door?';

    setUp(() async {
      final room = fixture();
      await room.openQuestions();
      // Addressed and admitted: the caller may write in Questions.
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
    });

    McpMention organizerMention() => (
      userId: fixture().organizer,
      offset: _offset,
      length: organizerName.length + 1,
    );

    Future<JsonObject> question(String id) async =>
        messageItem(await fixture().readItems(scope: 'questions'), id);

    test(
      'an explicit mention of a Questions candidate is stored and alerts them as the app does',
      () async {
        final room = fixture();
        // The app's own question with the same explicit mention.
        final appId =
            (await room.app.createMessage(
                  beaconId: room.request,
                  userId: room.caller,
                  body: organizerBody,
                  threadItemId: await room.openQuestions(),
                  explicitMentionUserIds: [room.organizer],
                  explicitMentionOffsets: [_offset],
                  explicitMentionLengths: [organizerName.length + 1],
                ))['id']!
                as String;
        final appAlerts = await mentionAlerts(appId, room.organizer);
        expect(
          appAlerts,
          greaterThan(0),
          reason: 'the app alerts the mentioned candidate',
        );

        final id = postedId(
          await room.write(
            'ask-door',
            organizerBody,
            scope: 'questions',
            mentions: [organizerMention()],
          ),
        );

        final item = await question(id);
        expect(item['mentions'], [room.organizer]);
        expect(item['mentionSpans'], [
          {
            'userId': room.organizer,
            'offset': _offset,
            'length': organizerName.length + 1,
          },
        ]);
        final appRow = messageItem(
          await room.appMessages(
            room.caller,
            thread: await room.openQuestions(),
          ),
          id,
        );
        expect(item['mentionSpans'], appMentionSpans(appRow));
        expect(await mentionAlerts(id, room.organizer), appAlerts);
      },
    );

    test(
      'an explicit mention of a user who is not a Questions candidate is dropped and alerts nobody',
      () async {
        final room = fixture();
        final id = postedId(
          await room.write(
            'ask-door',
            outsiderBody,
            scope: 'questions',
            mentions: [mentionOf(member)],
          ),
        );

        final item = await question(id);
        expect(item['body'], containsPair('text', outsiderBody));
        expect(item['mentions'], isNot(contains(member)));
        expect(item['mentionSpans'], isEmpty);
        expect(await mentionAlerts(id, member), 0);
      },
    );

    test(
      'editing a question with a mention of a user who is not a Questions candidate drops it',
      () async {
        final room = fixture();
        final id = postedId(
          await room.write('ask-door', 'Which door?', scope: 'questions'),
        );

        postedId(
          await room.write(
            'ask-door-edit',
            outsiderBody,
            scope: 'questions',
            messageId: id,
            mentions: [mentionOf(member)],
          ),
        );

        final item = await question(id);
        expect(item['body'], containsPair('text', outsiderBody));
        expect(item['mentions'], isNot(contains(member)));
        expect(item['mentionSpans'], isEmpty);
        expect(await mentionAlerts(id, member), 0);
      },
    );
  });
});
