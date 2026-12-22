@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/plan/plan.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/beacon_plan_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../mcp/mcp_refusal_fixture.dart';
import '../trust/mcp_trust_pg_fixture.dart';
import 'mcp_plan_fixture.dart';

Future<void> _remove(PlanRoom room) async {
  await getIt<CoordinationCase>().removeFromRoom(
    beaconId: room.id,
    offerUserId: room.helper,
    actorUserId: room.author,
    reason: 'The volunteer has left the team.',
  );
  expect(await room.offer.isAdmitted(), isFalse);
}

Future<String> _post(PlanRoom room) async {
  final id = generateId('B');
  await room.api.oauth.query(
    '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, forward_policy, is_discoverable, published_at)
VALUES (@id, @author, '', '', 1, 0, 1, false, now())
''',
    {'id': id, 'author': room.author},
  );
  return id;
}

Future<void> main() => registerGrantTests('plan_denial', (fixture) {
  for (final role in [
    'forward recipient',
    'outsider',
    'removed helper',
    'blocked helper',
    'Post author',
  ]) {
    test(
      'Plan refusals for $role are indistinguishable from an unknown Request',
      () async {
        final room = await PlanRoom.create(fixture(), revisions: 3);
        final user = switch (role) {
          'forward recipient' => await room.offer.recipient('Reader only'),
          'outsider' => await PeopleReadPgFixture(
            fixture(),
          ).createUser('Stranger'),
          'Post author' => room.author,
          _ => room.helper,
        };
        final reader = await room.viewer(user);
        if (role == 'removed helper') await _remove(room);
        if (role == 'blocked helper') {
          await TrustPeoplePgFixture(fixture(), room.author).seedBlock(user);
        }
        if (role == 'forward recipient') {
          final visible = await reader.read('tentura_request_get', {
            'request_id': room.id,
          });
          expect(visible['id'], room.id);
        }
        final target = role == 'Post author' ? await _post(room) : room.id;
        final missing = generateId('B');
        final pairs = [
          for (final tool in planActions.values)
            (
              await reader.call(tool, {
                'request_id': target,
                if (tool == revisionTool) 'seq': 1,
              }),
              await reader.call(tool, {
                'request_id': missing,
                if (tool == revisionTool) 'seq': 1,
              }),
            ),
        ];
        for (final (denied, unknown) in pairs) {
          expectMcpRefusal(denied, 'request_unavailable');
          expect(denied.bodyBytes, unknown.bodyBytes);
          expectNoStep(denied, room);
          for (final value in [
            room.author,
            room.member,
            target,
            '"seq"',
            '"count"',
            '"revisionSeq"',
          ]) {
            expect(denied.body, isNot(contains(value)));
          }
        }
      },
    );
  }

  test(
    'removal cuts off the next history page even with a previously valid cursor',
    () async {
      final room = await PlanRoom.create(fixture(), revisions: 3);
      final reader = await room.viewer(room.helper);
      final page = await reader.history(room.id, limit: 1);
      expect(jsonRows(page['items']).single['seq'], 3);
      final cursor = more(page);
      await _remove(room);
      final denied = await reader.call(revisionsTool, {
        'request_id': room.id,
        'limit': 1,
        'cursor': cursor,
      });
      expectMcpRefusal(denied, 'request_unavailable');
      expectNoStep(denied, room);
      expect(
        denied.bodyBytes,
        (await reader.call(revisionsTool, {
          'request_id': generateId('B'),
        })).bodyBytes,
      );
    },
  );

  test(
    'a removed or foreign step cannot be opened through a different current Plan',
    () async {
      final room = await PlanRoom.create(fixture(), revisions: 3);
      final other = await _otherPlan(room);
      final reader = await room.viewer(room.author);
      final foreign = await reader.call(planTool, {
        'request_id': other,
        'step_id': room.a.id,
      });
      final removed = await reader.call(planTool, {
        'request_id': room.id,
        'step_id': room.b.id,
      });
      expectNoStep(foreign, room);
      expectNoStep(removed, room);
    },
  );

  for (final links in [false, true]) {
    test(
      '${links ? 'link' : 'history'} cursors are bound to Request, section, grant and contents',
      () async {
        final room = await PlanRoom.create(fixture(), revisions: 3);
        final other = await _otherPlan(room);
        await room.child(2);
        final reader = await room.viewer(room.author);
        final second = await room.viewer(room.author, discussion: true);
        expect(second.grant, isNot(reader.grant));
        expect((await second.appPlan(room.id))['revisionSeq'], 3);
        expect((await reader.appPlan(other))['revisionSeq'], 1);
        final page = links
            ? (await reader.plan(room.id, limit: 1))['links']! as JsonObject
            : await reader.history(room.id, limit: 1);
        final cursor = more(page);
        final mid = cursor.length ~/ 2;
        final tampered = cursor.replaceRange(
          mid,
          mid + 1,
          cursor[mid] == 'A' ? 'B' : 'A',
        );
        for (final (who, request, section, value) in [
          (reader, other, links, cursor),
          (reader, room.id, !links, cursor),
          (second, room.id, links, cursor),
          (reader, room.id, links, tampered),
        ]) {
          expectInvalidPage(
            await who.call(section ? planTool : revisionsTool, {
              'request_id': request,
              (section ? 'links_limit' : 'limit'): 1,
              (section ? 'links_cursor' : 'cursor'): value,
            }),
          );
        }
      },
    );
  }
});

Future<String> _otherPlan(PlanRoom room) async {
  final id = await room.child(1);
  await getIt<BeaconPlanCase>().save(
    actorId: room.author,
    beaconId: id,
    baseSeq: 0,
    comment: revisionComment,
    stepsJson: PlanSnapshot([
      PlanStepSnapshot(
        id: newPlanStepId(),
        title: 'Separate task',
        description: 'Another room',
        assigneeId: room.author,
      ),
    ]).encode(),
  );
  return id;
}
