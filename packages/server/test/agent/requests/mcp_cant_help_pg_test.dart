@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';
import 'mcp_respond_pg_fixture.dart';

Future<void> main() => RequestPgFixture.register('cant_help', (fixture) {
  group('Declining a Request in the inbox', () {
    test('the inbox item is rejected only after confirmation', () async {
      final data = fixture();
      final id = await data.seedResponseRequest();
      final args = {'request_id': id};
      final before = await data.inboxItem(id);
      expect(before['status'], unansweredInboxItem);

      final pending = expectConfirmationRequired(
        await data.call(cantHelpTool, 'decline-forward', args),
      );
      expect(await data.inboxItem(id), before);

      expectApplied(
        await data.call(cantHelpTool, pending, args, confirm: true),
      );
      expect((await data.inboxItem(id))['status'], rejectedInboxItem);
    });

    test('a read-only grant cannot reject the caller’s inbox item', () async {
      final data = fixture();
      final id = await data.seedResponseRequest();
      final before = await data.inboxItem(id);
      await data.expectWriteScopeRequired(cantHelpTool, {'request_id': id});
      expect(await data.inboxItem(id), before);
    });
  });
});
