@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/util/agent_operation_digest.dart';

import 'mcp_discussion_pg_fixture.dart';

Future<void> main() => DiscussionPgFixture.register('discussion_post', (
  fixture,
) {
  test(
    'retrying a post returns the same message and stores one send key',
    () async {
      final room = fixture();
      const operation = 'arrange-pickup';
      const body = 'I can bring the van.';
      final first = postedId(await room.post(operation, body));
      expect(postedId(await room.post(operation, body)), first);

      final key = deriveAgentOperationKey(
        room.data.grant.id,
        discussionPost,
        operation,
        0,
        64,
      );
      expect(key, startsWith('ag1_'));
      final rows = await room.messages();
      expect(rows, hasLength(1));
      expect(rows.single['id'], first);
      expect(rows.single['author_id'], room.caller);
      expect(rows.single['body'], body);
      expect(rows.single['client_message_id'], key);
    },
  );

  test('only agent posts are marked via_agent for the same author', () async {
    final room = fixture();
    final human = await room.humanMessage('I have the keys.');
    final agent = postedId(await room.post('arrival', 'Arriving at noon.'));
    final rows = await room.messages();
    expect(
      rows.singleWhere((r) => r['id'] == human),
      containsPair('via_agent', false),
    );
    expect(
      rows.singleWhere((r) => r['id'] == agent),
      containsPair('via_agent', true),
    );
  });

  test(
    'removing the calling grant preserves the agent mark but clears its reference',
    () async {
      final room = fixture();
      final id = postedId(await room.post('pickup', 'Meet at the library.'));
      final grant = room.data.grant.id;
      final before = (await room.messages()).single;
      expect(before['id'], id);
      expect(before['via_agent'], isTrue);
      expect(before['via_agent_grant_id'], grant);
      final deleted = await room.mcp.oauth.query(
        'DELETE FROM public.agent_grant WHERE id = @grant::uuid RETURNING id',
        {'grant': grant},
      );
      expect(deleted, hasLength(1));
      expect((await room.messages()).single, {
        ...before,
        'via_agent_grant_id': null,
      });
    },
  );
});
