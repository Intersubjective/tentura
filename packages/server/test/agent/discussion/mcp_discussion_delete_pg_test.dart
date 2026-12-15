@Tags(['pg'])
library;

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

Future<void> main() => DiscussionPgFixture.register('discussion_delete', (
  fixture,
) {
  Future<http.Response> remove(String id, {String? confirmation}) {
    final room = fixture();
    return room.data.call(
      'tentura_discussion_delete',
      confirmation ?? 'remove-pickup',
      {'request_id': room.request, 'message_id': id},
      confirm: confirmation == null ? null : true,
    );
  }

  test(
    'deleting the caller’s message requires confirmation before any change',
    () async {
      final room = fixture();
      final id = await room.humanMessage('I can drive.');
      final before = await room.messages();
      expect(before.single['id'], id);
      expect(expectConfirmationRequired(await remove(id)), 'remove-pickup');
      expect(await room.messages(), before);
    },
  );

  test(
    'confirming deletion removes the caller’s message from storage and discussion history',
    () async {
      final room = fixture();
      final id = await room.humanMessage('I can drive.');
      final other = await room.humanMessage('I have the keys.', other: true);
      expect(await room.readIds(), unorderedEquals([id, other]));
      final pending = expectConfirmationRequired(await remove(id));
      expectApplied(await remove(id, confirmation: pending));
      expect((await room.messages()).single['id'], other);
      expect(await room.readIds(), [other]);
    },
  );

  test(
    'confirmation does not authorize deletion of another member’s message',
    () async {
      final room = fixture();
      final id = await room.humanMessage('I have the keys.', other: true);
      final before = await room.messages();
      expect(before.single['id'], id);
      final pending = expectConfirmationRequired(await remove(id));
      expectWriteDenied(await remove(id, confirmation: pending));
      expect(await room.messages(), before);
    },
  );
});
