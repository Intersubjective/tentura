@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_exfiltration_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

Future<void> main() => DiscussionPgFixture.register('discussion_privacy', (
  fixture,
) {
  test(
    'a stored phantom email in a post triggers a private contact refusal without sending',
    () async {
      final room = fixture();
      const email = 'driver@example.com';
      await importPhantomContact(room.data.privacy, room.caller, email: email);
      final before = await room.messages();
      final response = await room.post(
        'share-driver',
        'Ask $email about pickup.',
      );
      expectPrivacyRefusal(response, storedContactReason, [email]);
      expect(await room.messages(), before);
    },
  );
});
