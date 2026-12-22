@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/utils/id.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_knowledge_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import 'mcp_delegated_coordination_fixture.dart';

Future<void> main() => registerGrantTests('steward_promotion', (fixture) {
  late DelegatedRequest r;
  late String helper;
  const promote = DelegatedAction.promote;
  setUp(() async {
    r = await DelegatedRequest.seed(fixture());
    helper = await r.people.createUser('Driver');
    await r.volunteer(helper, admit: true);
  });

  Future<Object?> appRole() async {
    final participants = jsonRows(
      await r.author.graph(
        'BeaconParticipantList',
        'BeaconParticipantList(beaconId: "${r.id}") { userId role roomAccess }',
      ),
    );
    final driver = participants.singleWhere((row) => row['userId'] == helper);
    expect(driver['roomAccess'], RoomAccessBits.admitted);
    return driver['role'];
  }

  test(
    'the author promotes an admitted helper once in the app participant list',
    () async {
      expect(await appRole(), isNot(BeaconParticipantRoleBits.steward));
      for (var attempt = 0; attempt < 2; attempt++) {
        await r.author.apply(promote, r.target(helper));
        expect(await appRole(), BeaconParticipantRoleBits.steward);
        expect(await r.rows('beacon_steward'), [
          containsPair('user_id', helper),
        ]);
      }
    },
  );

  test(
    'a newly promoted steward cannot promote, invite or remove someone from Questions',
    () async {
      await r.author.apply(promote, r.target(helper));
      final steward = await r.viewer(helper);
      final other = await r.people.createUser('Packer');
      await r.volunteer(other, admit: true);
      await r.expectNotAuthor(steward, promote, other);
      await r.expectNotAuthor(steward, DelegatedAction.create, r.member.id);
      await r.expectNotAuthor(steward, DelegatedAction.ban, other);
    },
  );

  for (final role in ['steward', 'helper', 'candidate', 'outsider']) {
    test(
      'a $role sees the same refusal for promotion as for an unknown Request',
      () async {
        final caller = await r.viewer(await r.people.createUser(role));
        if (role != 'outsider') {
          await r.volunteer(caller.id, admit: role != 'candidate');
        }
        if (role == 'steward') await r.appManage(promote, caller.id);
        await r.expectNotAuthor(caller, promote, helper);
      },
    );
  }

  test(
    'an unknown promotion target gives a documented refusal without changing roles',
    () async {
      final before = await r.effects();
      final reply = await r.author.attempt(promote, r.target(generateId('U')));
      final details = refusal(expectDocumentedCode(reply));
      expect(
        details['code'],
        isIn(['person_unavailable', 'request_unavailable', 'invalid_target']),
      );
      expect(await r.effects(), before);
    },
  );
});
