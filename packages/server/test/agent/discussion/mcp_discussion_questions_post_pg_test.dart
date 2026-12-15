@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import 'mcp_discussion_pg_fixture.dart';

Future<void> main() => DiscussionPgFixture.register(
  'questions_post',
  (fixture) {
    late String lobby;
    setUp(() async {
      final room = fixture();
      lobby = generateId('C');
      await room.mcp.oauth.query(
        '''
INSERT INTO public.coordination_item
  (id, beacon_id, kind, status, title, body, creator_id, published, published_at, source, ordering)
VALUES (@lobby, @id, 7, 0, 'Questions', '', @author, true, now(), 0, 0)
''',
        {'lobby': lobby, 'id': room.request, 'author': room.organizer},
      );
    });

    Future<void> address({required bool declined}) {
      final room = fixture();
      return room.mcp.oauth.query(
        '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id, recipient_rejected)
VALUES (@id, @author, @recipient, @declined)
''',
        {
          'id': room.request,
          'author': room.organizer,
          'recipient': room.caller,
          'declined': declined,
        },
      );
    }

    Future<void> expectLevel(int level) async {
      final room = fixture();
      final rows = await room.mcp.oauth.query(
        'SELECT access FROM public.questions_access_levels(@id, ARRAY[@viewer]::text[])',
        {'id': room.request, 'viewer': room.caller},
      );
      expect(rows.single.single, level);
    }

    const body = 'Which entrance should I use?';
    test('a member with write access posts only to Questions', () async {
      final room = fixture();
      await address(declined: false);
      await room.admitCaller();
      await expectLevel(2);
      final discussion = await room.humanMessage('I can help.');
      final question = postedId(
        await room.post('ask', body, scope: 'questions'),
      );
      expect(await room.readIds(scope: 'questions'), [question]);
      expect(await room.readIds(), [discussion]);
      final rows = await room.messages();
      final row = rows.where((r) => r['thread_item_id'] == lobby).single;
      expect(row['id'], question);
      expect(row['author_id'], room.caller);
      expect(row['body'], body);
    });

    for (final (level, viewer) in [
      (0, 'a user outside the addressed audience'),
      (1, 'a read-only recipient who answered Can’t help'),
    ]) {
      test('Questions refuses a post from $viewer', () async {
        final room = fixture();
        if (level == 1) await address(declined: true);
        await expectLevel(level);
        final before = await room.messages();
        expectWriteDenied(await room.post('ask', body, scope: 'questions'));
        expect(await room.messages(), before);
      });
    }
  },
  admitted: false,
);
