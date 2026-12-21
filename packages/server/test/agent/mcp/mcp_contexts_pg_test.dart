@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_knowledge_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

Future<void> main() async {
  final noHasura = await knowledgeHasuraSkipReason();
  await McpPgFixture.register('contexts', (fixture) {
    test(
      'context membership is unique, two-way and scoped to the signed-in viewer',
      () async {
        final mcp = fixture();
        final people = PeopleReadPgFixture(mcp);
        final owner = await KnowledgeViewer.create(
          mcp,
          await people.createUser('Gardener'),
        );
        final other = await KnowledgeViewer.create(
          mcp,
          await people.createUser('Builder'),
        );
        const args = {'name': 'gardening'};
        await owner.write(contextAdd, 'garden', args);

        // ContextFetch is Hasura, not the server's V2 GraphQL schema.
        final graph = await startKnowledgeHasura(mcp);
        await graph(
          other,
          'mutation { insert_user_context_one(object: {context_name:"building"}) {context_name} }',
        );
        Future<void> check(List<String> mine) async {
          for (final viewer in [owner, other]) {
            final expected = viewer == owner ? mine : ['building'];
            final result = await graph(
              viewer,
              '{ user_context { context_name } }',
            );
            final names = jsonRows(
              result['user_context'],
            ).map((row) => row['context_name']);
            expect(names, unorderedEquals(expected));
            final items = jsonRows(
              (await viewer.read(contextsList))['contexts'],
            );
            expect(items, [
              for (final name in expected)
                containsPair('name', readText(name, by: 'self')),
            ]);
          }
        }

        await check(['gardening']);
        await owner.write(contextAdd, 'garden-again', args);
        await check(['gardening']);
        await owner.write(contextDelete, 'leave', args, destructive: true);
        await check([]);
      },
      timeout: const Timeout(Duration(minutes: 3)),
      skip: noHasura,
    );
  });
}
