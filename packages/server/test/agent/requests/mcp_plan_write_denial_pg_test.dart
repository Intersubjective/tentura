@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/utils/id.dart';

import '../grants/agent_grants_pg_fixture.dart'
    show AgentGrantsPgFixture, revokeGrant;
import '../mcp/mcp_transport_fixture.dart';
import '../trust/mcp_trust_pg_fixture.dart';
import 'mcp_plan_write_fixture.dart';

Future<void>
main() => registerGrantTests('plan writes enforce current access', (fixture) {
  test(
    'a stale draft from a forward recipient reveals neither the competing edit nor its author',
    () async {
      final room = await PlanRoom.create(fixture(), revisions: 2);
      final recipient = await room.offer.recipient('Reader only');
      final reader = await room.editor(recipient);
      final request = await reader.read('tentura_request_get', {
        'request_id': room.id,
      });
      expect(request['id'], room.id);
      final before = await reader.planEffects();
      final denied = await reader.attemptPlan(
        saveTool,
        room.id,
        'stale-draft',
        room.editA('Open at noon'),
      );
      expectMcpRefusal(denied, 'request_unavailable');
      expectNoStep(denied, room);
      for (final secret in [
        room.author,
        room.member,
        'theirActorIds',
        'theirStepIds',
        'revisionSeq',
        'actorId',
      ]) {
        expect(denied.body, isNot(contains(secret)));
      }
      expect(await reader.planEffects(), before);
    },
  );

  for (final status in [BeaconStatus.open, BeaconStatus.closed]) {
    for (final role in [
      'forward recipient',
      'outsider',
      'removed helper',
      'blocked helper',
      'Post author',
    ]) {
      test(
        'all ${status.name} Plan writes by a $role give the unknown Request response',
        () async {
          final room = await PlanRoom.create(fixture(), revisions: 2);
          final user = switch (role) {
            'forward recipient' => await room.offer.recipient('Reader only'),
            'outsider' => await PeopleReadPgFixture(
              fixture(),
            ).createUser('Stranger'),
            'Post author' => room.author,
            _ => room.helper,
          };
          final caller = await room.editor(user);
          if (role == 'removed helper') await room.removeHelper();
          if (role == 'blocked helper') {
            await TrustPeoplePgFixture(fixture(), room.author).seedBlock(user);
          }
          var target = room.id;
          if (role == 'Post author') {
            target = generateId('B');
            await fixture().oauth.query(
              '''
INSERT INTO public.beacon
 (id,user_id,title,description,kind,status,forward_policy,is_discoverable,published_at)
VALUES (@id,@author,'','',1,0,1,false,now())''',
              {'id': target, 'author': user},
            );
          }
          if (status == BeaconStatus.closed) {
            await room.seedStatus(status, target: target);
          }
          final before = await caller.planEffects();
          final missing = generateId('B');
          for (final (i, tool) in planWrites.values.indexed) {
            final send = tool == cantTool
                ? caller.confirmedPlan
                : caller.attemptPlan;
            final denied = await send(
              tool,
              target,
              'denied-$i',
              room.action(tool),
            );
            final unknown = await send(
              tool,
              missing,
              'missing-$i',
              room.action(tool),
            );
            expectMcpRefusal(denied, 'request_unavailable');
            expectNoStep(denied, room);
            expect(denied.bodyBytes, unknown.bodyBytes, reason: tool);
          }
          expect(await caller.planEffects(), before);
        },
      );
    }
  }

  test(
    'a closed Request refuses all five actions even for an admitted assignee',
    () async {
      final room = await PlanRoom.create(fixture(), revisions: 2);
      final helper = await room.editor(room.helper);
      await room.seedStatus(BeaconStatus.closed);
      final before = await helper.planEffects();
      for (final (i, tool) in planWrites.values.indexed) {
        final send = tool == cantTool
            ? helper.confirmedPlan
            : helper.attemptPlan;
        expectMcpRefusal(
          await send(tool, room.id, 'closed-$i', room.action(tool)),
          'plan_not_editable',
        );
      }
      expect(await helper.planEffects(), before);
    },
  );

  for (final tool in [saveTool, cantTool]) {
    test('$tool cannot assign a step to a forward recipient', () async {
      final room = await PlanRoom.create(fixture());
      final helper = await room.editor(room.helper);
      final recipient = await room.offer.recipient('Not admitted');
      final before = await helper.planEffects();
      final result = tool == saveTool
          ? await helper.attemptPlan(
              tool,
              room.id,
              'assign',
              draft(1, [
                {'id': room.a.id, 'assigneeId': recipient},
                {'id': room.b.id},
              ]),
            )
          : await helper.confirmedPlan(tool, room.id, 'handover', {
              'step_id': room.a.id,
              'base_revision_seq': 1,
              'option': 'handover',
              'toUserId': recipient,
            });
      expectMcpRefusal(result, 'assignee_unavailable');
      expect(await helper.planEffects(), before);
    });
  }

  test('a read-only grant cannot discover or call any Plan write', () async {
    final room = await PlanRoom.create(fixture(), revisions: 2);
    final reader = await room.viewer(room.helper);
    final names = listedMcpToolNames(
      await listMcpTools(fixture().probe, reader.token),
    );
    expect(names, contains(planTool));
    final before = await reader.planEffects();
    for (final (i, tool) in planWrites.values.indexed) {
      expect(names, isNot(contains(tool)));
      expectMcpScopeDenial(
        await reader.attemptPlan(tool, room.id, 'read-$i', room.action(tool)),
        'requests.write',
      );
    }
    expect(await reader.planEffects(), before);
  });

  for (final revoke in [true, false]) {
    test(
      'pending confirmations cannot outlive ${revoke ? 'grant revocation' : 'room membership'}',
      () async {
        final room = await PlanRoom.create(fixture(), revisions: 2);
        final helper = await room.editor(room.helper, allOutward: true);
        for (final (i, tool) in planWrites.values.indexed) {
          expectConfirmationRequired(
            await helper.attemptPlan(
              tool,
              room.id,
              'pending-$i',
              room.action(tool),
            ),
          );
        }
        if (revoke) {
          await fixture().expectMutationSuccess(
            helper.jwt,
            revokeGrant(helper.grant),
            'agentGrantRevoke',
          );
        } else {
          await room.removeHelper();
        }
        final before = await helper.planEffects();
        for (final (i, tool) in planWrites.values.indexed) {
          final denied = await helper.attemptPlan(
            tool,
            room.id,
            'pending-$i',
            room.action(tool),
            confirm: true,
          );
          if (revoke) {
            expect(denied.statusCode, inInclusiveRange(400, 499));
          } else {
            expectMcpRefusal(denied, 'request_unavailable');
          }
        }
        expect(await helper.planEffects(), before);
        expect(await helper.usage(), 0);
      },
    );
  }
});
