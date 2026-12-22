@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_knowledge_pg_fixture.dart'
    show KnowledgeViewer, knowledgeHasuraSkipReason, startKnowledgeHasura;
import '../requests/mcp_forward_controls_fixture.dart';
import 'mcp_post_lifecycle_pg_fixture.dart' show appClose, expire;

Future<void> main() async {
  final noHasura = await knowledgeHasuraSkipReason();
  await registerGrantTests('open_forwarding', (fixture) {
    late RequestPgFixture author;
    setUp(() async => author = await controlGrant(fixture()));

    Future<void> open(String id) async {
      final before = await controlState(fixture());
      expectApplied(
        await author.call(openForwarding, 'open-forwarding', {'post_id': id}),
      );
      final result = await fixture().oauth.query(
        'SELECT forward_policy FROM public.beacon WHERE id = @id',
        {'id': id},
      );
      expect(result.single.single, 1);
      expect(
        (await controlState(fixture()))['beacon_forward_edge'],
        before['beacon_forward_edge'],
      );
    }

    test('an author can enable forwarding without sending the Post', () async {
      await open(await controlPost(author));
    });

    // The policy is exposed by the app's Hasura read, not postSummary.
    // This is required evidence, not an optional second check of the SQL.
    test(
      'an author can enable forwarding without sending the Post and see it open in the app',
      () async {
        final id = await controlPost(author);
        final graph = await startKnowledgeHasura(fixture());
        final viewer = await KnowledgeViewer.create(fixture(), grantOwner);
        Future<Object?> policy() async {
          final data = await graph(
            viewer,
            'query { beacon_by_pk(id: "$id") { forward_policy } }',
          );
          return (data['beacon_by_pk']! as JsonObject)['forward_policy'];
        }

        expect(await policy(), 0);
        author = await controlGrant(fixture());
        await open(id);
        expect(await policy(), 1);
      },
      skip: noHasura,
      timeout: const Timeout(Duration(minutes: 2)),
    );

    for (final scenario in [
      'another author',
      'Request',
      'draft',
      'closed',
      'expired',
      'already open',
    ]) {
      test(
        'opening forwarding refuses $scenario without changing policy or delivering',
        () async {
          final id = scenario == 'Request'
              ? (await ForwardShare.create(fixture())).id
              : await controlPost(
                  author,
                  draft: scenario == 'draft',
                  open: scenario == 'already open',
                );
          var actor = author;
          switch (scenario) {
            case 'another author':
              actor = await controlGrant(
                fixture(),
                user: await fixture().createUser(),
              );
            case 'closed':
              await appClose(author, id);
            case 'expired':
              await expire(author, id);
          }
          final before = await controlState(fixture());
          refused(
            await actor.call(openForwarding, 'cannot-open', {'post_id': id}),
            code: isA<String>().having(
              (code) => code.trim(),
              'refusal code',
              isNotEmpty,
            ),
          );
          expect(await controlState(fixture()), before);
        },
      );
    }
  });
}
