@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

Future<void> main() => DiscussionPgFixture.register('discussion_edit', (
  fixture,
) {
  test(
    'editing the caller’s message changes its body in place and records the edit time',
    () async {
      final room = fixture();
      final id = await room.humanMessage('Meet at noon.');
      expect((await room.messages()).single['edited_at'], isNull);
      const update = 'Meet at one.';
      expectApplied(await room.post('change-time', update, messageId: id));
      final row = (await room.messages()).single;
      expect(row['id'], id);
      expect(row['body'], update);
      expect(row['edited_at'], isNotNull);
    },
  );

  test('a member cannot edit another member’s message', () async {
    final room = fixture();
    final id = await room.humanMessage('Meet at noon.', other: true);
    final before = await room.messages();
    expect(before.single['id'], id);
    expectWriteDenied(
      await room.post('change-time', 'Meet at one.', messageId: id),
    );
    expect(await room.messages(), before);
  });
});
