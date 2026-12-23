@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_people_read_pg_fixture.dart' show PeopleReadPgFixture;
import '../mcp/mcp_pg_fixture.dart' show expectMcpScopeDenial;
import '../trust/mcp_trust_pg_fixture.dart';
import 'mcp_fact_fixture.dart' show FactRoom;
import 'mcp_request_reuse_fixture.dart';

Future<void> main() => lifecycleTests('request_reuse_denial', (fixture) {
  test(
    'unknown, hidden, blocked, no longer shared, foreign draft and Post sources get one identical refusal and write nothing',
    () async {
      final f = fixture();
      final hidden = await f.seed();
      final draft = await f.seed(status: BeaconStatus.draft);
      final withdrawn = await f.seed();
      final caller = await f.reader(withdrawn);
      expect(await caller.canSee(withdrawn), isTrue);
      await f.api.oauth.query(
        'UPDATE public.beacon_forward_edge SET cancelled_at = now() '
        'WHERE beacon_id = @id',
        {'id': withdrawn},
      );
      // Another author, so that only this Request is behind the block.
      final organizer = await writer(
        f.api,
        await PeopleReadPgFixture(f.api).createUser('Market organizer'),
      );
      final blocked = await FactRoom.create(f.api, owner: organizer.id);
      await blocked.invite(user: caller.id);
      expect(await caller.canSee(blocked.id), isTrue);
      await TrustPeoplePgFixture(f.api, organizer.id).seedBlock(caller.id);
      final post = await FactRoom.create(f.api, owner: f.author.id, post: true);
      await post.invite(user: caller.id);
      expect(await caller.canSee(post.id), isTrue);
      for (final id in [hidden, draft, withdrawn, blocked.id]) {
        expect(await caller.canSee(id), isFalse);
      }
      final facts = [
        await pinFact(withdrawn, f.author.id, 'Meet here'),
        await post.pin('Meet there'),
      ];

      final before = await workEffects(f);
      JsonObject? unknown;
      for (final source in [
        generateId('B'),
        hidden,
        draft,
        withdrawn,
        blocked.id,
        post.id,
      ]) {
        final response = await caller.call(
          reuseTool,
          reuseInput(
            source,
            operation: 'try-$source',
            extra: {'copy_plan': true, 'fact_ids': facts},
          ),
        );
        expectMcpRefusal(response, 'request_unavailable');
        for (final secret in [
          source,
          'Move the community desk',
          'Orchard',
          f.author.id,
          organizer.id,
          'Garden organizer',
          'Market organizer',
        ]) {
          expect(response.body, isNot(contains(secret)));
        }
        final result = requireResult(response);
        unknown ??= result;
        expect(result, unknown);
        expect(await workEffects(f), before);
      }
    },
  );

  test('a grant that can only read is challenged for requests.write', () async {
    final f = fixture();
    final source = await f.seed();
    final caller = await writer(
      f.api,
      (await f.reader(source)).id,
      scopes: ['tentura.read'],
    );
    final before = await workEffects(f);
    expectMcpScopeDenial(
      await caller.call(reuseTool, reuseInput(source)),
      'requests.write',
    );
    expect(await workEffects(f), before);
  });
});
