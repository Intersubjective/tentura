@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import 'mcp_knowledge_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('contacts', (fixture) {
  test(
    'private contact names round-trip through the app and MCP until deleted',
    () async {
      final mcp = fixture();
      final people = PeopleReadPgFixture(mcp);
      await people.installForwardGraph();
      final owner = await KnowledgeViewer.create(
        mcp,
        await people.createUser('Owner'),
      );
      final peer = await KnowledgeViewer.create(
        mcp,
        await people.createUser('Neighbour'),
      );
      await people.voteFor(owner.id, peer.id);
      await people.voteFor(peer.id, owner.id);

      Future<void> check(String? name) async {
        for (final viewer in [owner, peer]) {
          final expected = viewer == owner ? name : null;
          final contacts = await viewer.graph(
            'myContacts',
            'myContacts { subjectId contactName }',
          );
          expect(contacts, [
            if (expected != null)
              {'subjectId': peer.id, 'contactName': expected},
          ]);
          final person = await viewer.person(
            viewer == owner ? peer.id : owner.id,
          );
          expect(
            person['contactName'],
            expected == null ? isNull : readText(expected, by: 'self'),
          );
          final listed = jsonRows(
            (await viewer.read('tentura_contacts_list'))['contacts'],
          );
          expect(listed, [
            if (expected != null)
              allOf(
                containsPair('subjectId', peer.id),
                containsPair('contactName', readText(expected, by: 'self')),
              ),
          ]);
        }
      }

      for (final (index, name) in [
        'North gardener',
        'Seed collector',
      ].indexed) {
        await owner.update(peer.id, 'rename-$index', {'contact_name': name});
        await check(name);
      }
      await owner.privateMutation(
        'mutation { contactSet(subjectUserId: "${peer.id}", contactName: "From app") }',
        'contactSet',
      );
      await check('From app');
      await owner.write('tentura_contact_delete', 'forget-name', {
        'person_id': peer.id,
      }, destructive: true);
      await check(null);
    },
  );

  for (final tool in [personUpdate, 'tentura_contact_delete']) {
    test('$tool refuses unknown contacts without changing state', () async {
      final mcp = fixture();
      final owner = await KnowledgeViewer.create(
        mcp,
        await PeopleReadPgFixture(mcp).createUser('Owner'),
      );
      final missing = generateId('U');
      final before = await owner.privateBoundary();
      Future<String> attempt(String operation) async {
        final args = {
          'operation_id': operation,
          'person_id': missing,
          if (tool == personUpdate) 'contact_name': 'Unknown neighbour',
        };
        var denied = refusal(await owner.call(tool, args));
        if (denied['code'] == 'confirmation_required') {
          denied = refusal(await owner.call(tool, {...args, 'confirm': true}));
        }
        expect(denied['code'], isNot('confirmation_required'));
        expect(await owner.privateBoundary(), before);
        return denied['code']! as String;
      }

      final code = await attempt('unknown-first');
      expect(await attempt('unknown-second'), code);
      expect(
        await owner.graph('myContacts', 'myContacts { subjectId contactName }'),
        isEmpty,
      );
      expect(await owner.privateBoundary(), before);
    });
  }
});
