@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_post_lifecycle_pg_fixture.dart';
import 'mcp_post_pg_fixture.dart';

// After every Post lifecycle step taken over MCP, who can read the Post Chat
// through tentura_discussion_read is exactly who the app lets read it: the
// author, the current addressees and nobody else. A user who left, and a user
// never addressed, get the refusal of an unknown Chat.
Future<void> main() => registerPostTests('post_chat_access', (fixture) {
  late RequestPgFixture data;
  late String stays;
  late String leaves;
  late String former;
  late String stranger;
  late String id;
  late ConfirmationGrant staysGrant;
  late ConfirmationGrant leavesGrant;

  setUp(() async {
    data = fixture();
    stays = await peer(data, 'Staying addressee');
    leaves = await peer(data, 'Leaving addressee');
    former = await peer(data, 'Former addressee');
    stranger = await peer(data, 'Stranger');
    id = await publishedPost(data, [stays, leaves, former]);
    // Even when one member returns, another remains outside the Chat.
    await appLeave(data, former, id);
    staysGrant = await writeGrant(data, stays);
    leavesGrant = await writeGrant(data, leaves);
  });

  String inHours(int hours) =>
      DateTime.now().toUtc().add(Duration(hours: hours)).toIso8601String();

  // Each step runs after the leaving addressee has left over MCP, so the
  // "removed" principal is checked after every transition.
  final transitions = <String, Future<void> Function()>{
    'leave': () async {},
    'return': () async => expectApplied(
      await lifecycle(data, returnTool, id, as: leavesGrant),
    ),
    'shorten': () async => expectApplied(
      await lifecycle(
        data,
        shortenTool,
        id,
        extra: {'expires_at': inHours(4)},
      ),
    ),
    'close': () async => expectApplied(await lifecycle(data, closeTool, id)),
    'expiry': () => expire(data, id),
    'mute': () async => expectApplied(
      await lifecycle(data, muteTool, id, as: staysGrant),
    ),
    'unmute': () async {
      expectApplied(await lifecycle(data, muteTool, id, as: staysGrant));
      expectApplied(await lifecycle(data, unmuteTool, id, as: staysGrant));
    },
  };

  for (final MapEntry(key: step, value: run) in transitions.entries) {
    test(
      'after $step the Post Chat is open to exactly whom the app opens it',
      () async {
        for (final user in [data.owner, stays, leaves]) {
          expect(
            await expectChatMatchesApp(data, user, id),
            isTrue,
            reason: 'Every addressee and the author read before any step',
          );
        }
        expectApplied(await lifecycle(data, leaveTool, id, as: leavesGrant));
        await run();

        final principals = {
          'author': data.owner,
          'current addressee': stays,
          'addressee who left': leaves,
          'still away': former,
          'never addressed': stranger,
        };
        final allowed = <String, bool>{
          for (final MapEntry(key: role, value: user) in principals.entries)
            role: await expectChatMatchesApp(
              data,
              user,
              id,
              label: '$step / $role',
            ),
        };
        expect(
          allowed['author'],
          isTrue,
          reason: 'Author retains history after $step',
        );
        expect(
          allowed['current addressee'],
          isTrue,
          reason: 'Current addressee retains history after $step',
        );
        expect(allowed['still away'], isFalse);
        expect(allowed['never addressed'], isFalse);
        expect(
          allowed['addressee who left'],
          step == 'return',
          reason: 'Only a return lets the removed addressee back in',
        );
      },
    );
  }
});
