@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/exception_codes.dart';

import '../grants/agent_grants_pg_fixture.dart' show AgentGrantsPgFixture;
import '../mcp/mcp_cooperation_fixture.dart';

Future<void> main() => controlTests('block_promote', (fixture) {
  test(
    'promoting one inherited block preserves only that person after release',
    () async {
      final c = fixture();
      final family = await c.cascade();
      expect((await c.appBlocks()).single['id'], family.origin);
      expect(
        (await c.appInherited(family.origin)).map((r) => r['id']),
        unorderedEquals([family.keep, family.release]),
      );
      final votes = await c.viewer.rows('vote_user');
      expectApplied(await c.write(promote, {'person_id': family.keep}));
      expect(await c.viewer.rows('vote_user'), votes);
      expect(await c.blockItems(blocks), unorderedEquals(await c.appBlocks()));
      expect(
        (await c.appBlocks()).map((r) => r['id']),
        unorderedEquals([family.origin, family.keep]),
      );
      expectApplied(
        await c.write('tentura_unblock', {'person_id': family.origin}),
      );
      expect(await c.trust.isBlocked(family.keep), isTrue);
      expect(await c.trust.isBlocked(family.release), isFalse);
      expect(await c.trust.isBlocked(family.origin), isFalse);
      expect((await c.blockItems(blocks)).single['id'], family.keep);
      expect(await c.blockItems(blocks), await c.appBlocks());
    },
  );

  test(
    'non-inherited, direct, self and unknown targets leave both block tables intact',
    () async {
      final c = fixture();
      final direct = await c.person('Direct');
      await c.appBlock(direct);
      final other = await c.person('Another owner');
      final foreign = await c.cascade(user: other);
      final ids = [
        await c.person('Free'),
        direct,
        c.owner,
        generateId('U'),
        foreign.keep,
      ];
      final before = await c.blockState();
      for (final id in ids) {
        expectMcpRefusal(
          await c.write(promote, {'person_id': id}),
          'person_unavailable',
        );
        expect(await c.blockState(), before);
      }
    },
  );

  test(
    'the app promotes only someone it already blocks and keeps a cascading block',
    () async {
      final c = fixture();
      final family = await c.cascade();
      final other = await c.person('Another owner');
      final foreign = await c.cascade(user: other);
      final before = await c.blockState();
      final notFound =
          '${const GeneralExceptionCodes(GeneralExceptionCode.idNotFoundException).codeNumber}';
      for (final id in [
        await c.person('Free'),
        c.owner,
        generateId('U'),
        foreign.keep,
      ]) {
        final refused = await c.data.mcp.graphqlBody(
          c.viewer.jwt,
          'mutation { userBlockPromote(objectId: "$id") }',
        );
        expect(
          jsonRows(refused['errors']).single['extensions'],
          containsPair('code', notFound),
        );
        expect(await c.blockState(), before);
      }
      // Already blocked directly: nothing to do, and the cascade stays on.
      expect(
        await c.mutate('userBlockPromote(objectId: "${family.origin}")'),
        isTrue,
      );
      expect(await c.blockState(), before);

      final keep = 'userBlockPromote(objectId: "${family.keep}")';
      expect(await c.mutate(keep), isTrue);
      expect(
        (await c.appBlocks()).map((r) => r['id']),
        unorderedEquals([family.origin, family.keep]),
      );
      // The app still lists a promoted person as inherited, so a second tap
      // must succeed and change nothing.
      final promoted = await c.blockState();
      expect(await c.mutate(keep), isTrue);
      expect(await c.blockState(), promoted);
    },
  );
});
