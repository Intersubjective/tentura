@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_knowledge_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('person_notes', (fixture) {
  test(
    'note search matches only my user and phantom notes, including edits and deletions',
    () async {
      final mcp = fixture();
      final people = PeopleReadPgFixture(mcp);
      final owner = await KnowledgeViewer.create(
        mcp,
        await people.createUser('Reader'),
      );
      final other = await KnowledgeViewer.create(
        mcp,
        await people.createUser('Other reader'),
      );
      final user = await people.createUser('Ada');
      await people.voteFor(owner.id, user);
      await people.voteFor(other.id, user);
      final phantom = await people.createPhantom(owner.id, 'Beth');
      final unrelated = await people.createPhantom(owner.id, 'Clara');
      await owner.update(unrelated, 'non-match', {'note': 'Shares seeds'});

      Future<void> search(KnowledgeViewer viewer, List<String> expected) async {
        final hits = jsonRows(
          await viewer.graph(
            'personNoteSearch',
            'personNoteSearch(q: "icycle") { subjectUserId subjectPhantomId }',
          ),
        );
        final ids = hits.map(
          (hit) => hit['subjectUserId'] ?? hit['subjectPhantomId'],
        );
        expect(ids, unorderedEquals(expected));
        final result = await viewer.read('tentura_person_note_search', {
          'query': 'icycle',
        });
        expect(result['person_ids'], unorderedEquals(ids));
      }

      Future<void> check(String id, String? body) async {
        final key = id == user ? 'subjectUserId' : 'subjectPhantomId';
        final sections = await owner.graph(
          'personNote',
          'personNote($key: "$id") { body }',
        );
        expect(sections, [
          if (body != null) {'body': body},
        ]);
        expect(
          (await owner.person(id))['note'],
          body == null ? isNull : readText(body, by: 'self'),
        );
      }

      // Replay the legacy person_update payload on a live Field member.
      await owner.update(user, 'legacy-person-update', {
        'note': 'Legacy-shaped call',
      });
      await check(user, 'Legacy-shaped call');
      await owner.update(phantom, 'initial-phantom', {'note': 'Has tools'});
      await check(phantom, 'Has tools');
      for (final id in [user, phantom]) {
        final body = 'Repairs bicycles near $id';
        await owner.update(id, 'edit-$id', {'note': body});
        await check(id, body);
      }
      await search(owner, [user, phantom]);
      await search(other, []);
      expect((await other.person(user))['note'], isNull);
      await owner.privateMutation(
        'mutation { personNoteUpsert(subjectUserId: "$user", body: "New bicycle") }',
        'personNoteUpsert',
      );
      await check(user, 'New bicycle');
      for (final id in [user, phantom]) {
        await owner.write('tentura_person_note_delete', 'delete-$id', {
          'person_id': id,
        }, destructive: true);
        await check(id, null);
        await search(owner, [if (id == user) phantom]);
      }
      await check(unrelated, 'Shares seeds');
      refusal(
        await other.call(personUpdate, {
          'operation_id': 'substitute',
          'person_id': phantom,
          'note': 'Foreign note',
        }),
      );
      await check(phantom, null);
    },
  );
});
