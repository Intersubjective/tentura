@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import '../trust/mcp_trust_pg_fixture.dart';
import 'mcp_admission_pg_fixture.dart';
import 'mcp_fact_write_fixture.dart';

Future<void> _remove(AdmissionOffer offer) async {
  await getIt<CoordinationCase>().removeFromRoom(
    beaconId: offer.id,
    offerUserId: offer.helper,
    actorUserId: offer.author,
    reason: 'Finished helping',
  );
  expect(await offer.isAdmitted(), isFalse);
}

Future<void> main() => registerGrantTests('fact_access', (fixture) {
  for (final role in [
    'outsider',
    'forward recipient',
    'removed member',
    'blocked member',
  ]) {
    test(
      'every Fact write hides the room from a $role just like an unknown Request',
      () async {
        final api = fixture();
        final offer = await AdmissionOffer.create(api, admitted: true);
        final room = FactRoom(api, offer.id, offer.author);
        final fact = await revisedCard(room);
        final user = switch (role) {
          'outsider' => await PeopleReadPgFixture(api).createUser('Visitor'),
          'forward recipient' => await room.invite(member: false),
          _ => offer.helper,
        };
        final caller = await FactSession.open(room, asUser: user);
        if (role == 'removed member') await _remove(offer);
        if (role == 'blocked member') {
          await TrustPeoplePgFixture(api, room.author).seedBlock(user);
        }
        final before = await caller.effects();
        for (final tool in factWrites.values) {
          final fields = actionFields(tool, fact);
          final denied = await caller.submit(tool, fields);
          final missing = await caller.submit(tool, {
            ...fields,
            'request_id': generateId('B'),
          });
          refused(denied);
          refused(missing);
          expect(denied.bodyBytes, missing.bodyBytes, reason: tool);
          absent(denied.body, [
            fact,
            room.id,
            'Current directions',
            'Original directions',
          ]);
          expect(await caller.effects(), before, reason: tool);
        }
      },
    );
  }

  test(
    'a card substituted from another writable Request is indistinguishable from a missing card',
    () async {
      final room = await FactRoom.create(fixture());
      final member = await FactSession.open(room);
      final other = await FactRoom.create(room.api, owner: member.who.id);
      final foreign = await revisedCard(other);
      final before = await member.effects();
      for (final tool in factWrites.values.where((tool) => tool != pinFact)) {
        final denied = await member.submit(tool, actionFields(tool, foreign));
        final unknown = await member.submit(
          tool,
          actionFields(tool, missingFact(foreign)),
        );
        refused(denied);
        refused(unknown);
        expect(denied.bodyBytes, unknown.bodyBytes, reason: tool);
        absent(denied.body, [foreign, other.id, 'Current directions']);
        expect(await member.effects(), before, reason: tool);
      }
    },
  );

  test(
    'discussion readers without write scope neither discover nor invoke any Fact mutation',
    () async {
      final room = await FactRoom.create(fixture());
      final fact = await revisedCard(room);
      final reader = await factReader(room.api, room.author, discussion: true);
      final tools = listedMcpToolNames(
        await listMcpTools(room.api.probe, reader.token),
      );
      expect(tools, contains(factGet));
      final caller = FactSession(room, reader);
      final before = await caller.effects();
      for (final tool in factWrites.values) {
        expect(tools, isNot(contains(tool)));
        expectMcpScopeDenial(
          await caller.attempt(tool, actionFields(tool, fact)),
          'discussions.write',
        );
      }
      expect(await caller.effects(), before);
    },
  );

  for (final revoke in [true, false]) {
    test(
      'confirming pending Fact writes after ${revoke ? 'grant revocation' : 'membership ends'} applies none of them',
      () async {
        final api = fixture();
        final offer = await AdmissionOffer.create(api, admitted: true);
        final room = FactRoom(api, offer.id, offer.author);
        final fact = await revisedCard(room);
        final caller = await FactSession.open(
          room,
          asUser: offer.helper,
          confirmAll: true,
        );
        final keys = <String, String>{};
        for (final tool in factWrites.values) {
          keys[tool] = expectConfirmationRequired(
            await caller.attempt(tool, actionFields(tool, fact)),
          );
        }
        if (revoke) {
          await api.expectMutationSuccess(
            caller.who.jwt,
            revokeGrant(caller.who.grant),
            'agentGrantRevoke',
          );
        } else {
          await _remove(offer);
        }
        final before = await caller.effects();
        for (final tool in keys.keys) {
          final response = await caller.attempt(
            tool,
            actionFields(tool, fact),
            operation: keys[tool],
            confirm: true,
          );
          if (revoke) {
            expectMcpUnauthenticated(response);
          } else {
            refused(response);
            expect(response.body, isNot(contains('confirmation_required')));
          }
          expect(await caller.effects(), before, reason: tool);
        }
        expect(await caller.who.usage(), 0);
      },
    );
  }
}, contactMatchHmacKeys: '1:fact-access-test-key');
