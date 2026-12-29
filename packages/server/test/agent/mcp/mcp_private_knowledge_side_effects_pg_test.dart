@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:image/image.dart' as image;
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/room_message_storage_fixture.dart';
import 'mcp_knowledge_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart' show expectUnknownTool;

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_MCP_PRIVATE_KNOWLEDGE_TEST_DB',
    defaultNamePrefix: 'tentura_test_mcp_knowledge',
  );
  final skip = await pgSkipReason(target);
  group('MCP private knowledge', () {
    late McpPgFixture mcp;
    final storage = RoomMediaMemoryStorage();
    setUpAll(() async {
      mcp = await startWithAvatarStorage(target, storage);
    });
    test(
      'private knowledge edits never notify, record activity, alter trust or spend outward budget',
      () async {
        await mcp.oauth.reset();
        final people = PeopleReadPgFixture(mcp);
        await people.installForwardGraph();
        final owner = await KnowledgeViewer.create(
          mcp,
          await people.createUser('Owner'),
        );
        final peer = await people.createUser('Member');
        final phantom = await people.createPhantom(owner.id, 'Neighbour');
        await people.voteFor(owner.id, peer);
        await people.voteFor(peer, owner.id);
        final before = await owner.privateBoundary();
        expect(before['units'], 0);

        // Also compare with the original snapshot after every edit so even
        // a later compensating write cannot hide an outward effect.
        Future<void> unchanged(String edit) async => expect(
          await owner.privateBoundary(),
          before,
          reason: 'outward effect after $edit',
        );
        await owner.update(peer, 'name', {'contact_name': 'Gardener'});
        await unchanged('contact');
        expect(
          await owner.graph(
            'myContacts',
            'myContacts { subjectId contactName }',
          ),
          [
            {'subjectId': peer, 'contactName': 'Gardener'},
          ],
        );
        await owner.update(peer, 'note', {'note': 'Shares seeds'});
        await unchanged('note');
        expect(
          (await owner.person(peer))['note'],
          readText('Shares seeds', by: 'self'),
        );
        final png = image.encodePng(image.Image(width: 32, height: 24));
        await owner.update(peer, 'portrait', {
          'photo': {'base64': base64Encode(png)},
        });
        await unchanged('avatar');
        expect(storage.objects, isNotEmpty);
        expect((await owner.person(peer))['hasPrivateAvatar'], isTrue);
        const labels = ['translation'];
        expect(
          refusal(
            await owner.call(personUpdate, {
              'operation_id': 'label-phantom',
              'person_id': phantom,
              'capabilities': labels,
            }),
          )['code'],
          isNotEmpty,
        );
        await unchanged('phantom labels');
        expect(
          await owner.graph(
            'phantomCapabilityLabels',
            'phantomCapabilityLabels(phantomId: "$phantom")',
          ),
          isEmpty,
        );
        expectUnknownTool(
          await owner.call(setPrivateLabels, {
            'operation_id': 'label-user',
            'person_id': peer,
            'slugs': labels,
          }),
        );
        await unchanged('user labels');
        expect(
          await owner.graph(
            'myPrivateLabelsForUser',
            'myPrivateLabelsForUser(subjectUserId: "$peer")',
          ),
          isEmpty,
        );
        await owner.write(contextAdd, 'context', {'name': 'gardening'});
        await unchanged('context');
        expect((await owner.read(contextsList))['contexts'], [
          containsPair('name', readText('gardening', by: 'self')),
        ]);
        expect(await owner.privateBoundary(), before);
      },
    );
  }, skip: skip);
}
