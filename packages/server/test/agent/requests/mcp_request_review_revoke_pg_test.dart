@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../grants/agent_grants_pg_fixture.dart' show AgentGrantsPgFixture;
import '../mcp/mcp_transport_fixture.dart';
import 'mcp_request_review_fixture.dart';

Future<void> main() => lifecycleTests('review_revoke', (fixture) {
  test(
    'neither confirmed nor unconfirmed MCP revocation removes finalized credit',
    () async {
      final r = await Review.open(fixture());
      await r.act('acknowledge');
      await r.act('acknowledge', who: r.b, args: {'attribution': 'named'});
      await r.finish();
      await r.seedCredit(r.author);
      await r.seedCredit(r.b);
      for (final viewer in [r.author, r.b]) {
        expect(await r.credits(viewer), ['transport']);
      }
      await _withdraw(r, r.author, 'withdraw-mine');
      expect(await r.credits(r.author), ['transport']);
      expect(await r.credits(r.b), ['transport']);
    },
  );
  test(
    'an unknown tag is refused without removing finalized credit or spending a unit',
    () async {
      final r = await Review.open(fixture());
      await r.act('acknowledge');
      await r.finish();
      await r.seedCredit(r.author);
      expect(await r.credits(r.author), ['transport']);
      final before = await r.snapshot(r.author);
      const key = 'unknown-tag';
      final args = {...r.revocation, 'tag': 'unknown_tag'};
      for (final confirm in [false, true]) {
        expectUnknownTool(
          await r.f.send(
            revokeTool,
            r.id,
            key: key,
            fields: args,
            confirm: confirm,
          ),
        );
      }
      expect(await r.snapshot(r.author), before);
      expect(await r.credits(r.author), ['transport']);
    },
  );
  test(
    'revoking a tag I never gave changes nothing and returns the same response with or without a peer’s credit',
    () async {
      final r = await Review.open(fixture());
      await r.act('acknowledge', who: r.b);
      await r.finish();
      await r.seedCredit(r.b);
      expect(await r.credits(r.c), isEmpty);
      expect(await r.credits(r.b), ['transport']);
      Future<JsonObject> absent(String key) async {
        final before = await r.snapshot(r.c);
        final response = await _withdraw(r, r.c, key);
        expect((await r.snapshot(r.c))['rows'], before['rows']);
        return response;
      }

      final withPeer = await absent('with-peer');
      expect(await r.credits(r.b), ['transport']);
      await r.f.api.expectMutationSuccess(
        r.b.jwt,
        'mutation { revokeAcknowledgement(beaconId:"${r.id}", subjectId:"${r.a.id}", slug:"transport") }',
        'revokeAcknowledgement',
      );
      expect(await r.credits(r.b), isEmpty);
      expect(await absent('without-peer'), withPeer);
    },
  );
});

Future<JsonObject> _withdraw(
  Review r,
  KnowledgeViewer caller,
  String key,
) async {
  final before = await r.snapshot(caller);
  final credits = await r.credits(caller);
  final prompt = await r.f.send(
    revokeTool,
    r.id,
    caller: caller,
    key: key,
    fields: r.revocation,
  );
  expect(await r.snapshot(caller), before);
  final error = expectUnknownTool(prompt);
  expect(await r.credits(caller), credits);
  final reply = await r.f.send(
    revokeTool,
    r.id,
    caller: caller,
    key: key,
    fields: r.revocation,
    confirm: true,
  );
  expect(expectUnknownTool(reply), error);
  expect(await r.snapshot(caller), before);
  expect(await r.credits(caller), credits);
  return error;
}
