@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/beacon_plan_case.dart';

import 'mcp_plan_write_fixture.dart';

Future<void>
main() => registerGrantTests('plan restoration preserves step history', (
  fixture,
) {
  test(
    'an admitted member restores the removed step with its original execution record',
    () async {
      final room = await PlanRoom.create(fixture());
      final author = await room.viewer(room.author);
      final member = await room.editor(room.member);
      await getIt<BeaconPlanCase>().setDone(
        actorId: room.helper,
        stepId: room.b.id,
        done: true,
      );
      final ticked = jsonRows((await author.appPlan(room.id))['steps']).last;
      expect(ticked['id'], room.b.id);
      expect(ticked['doneAt'], isNotNull);
      expect(ticked['doneById'], room.helper);
      await author.appSave(room.id, 1, [room.a]);
      expect(
        jsonRows((await author.appPlan(room.id))['steps']).single['id'],
        room.a.id,
      );
      expect(
        await member.applyPlan(restoreTool, room.id, 'restore', restore(2)),
        outcome(3),
      );
      final app = await author.appPlan(room.id);
      expect(app['revisionSeq'], 3);
      final steps = jsonRows(app['steps']);
      expect(steps.map(PlanStepSnapshot.fromJson), [room.a, room.b]);
      expect(steps.last['doneAt'], ticked['doneAt']);
      expect(steps.last['doneById'], ticked['doneById']);
      expect(
        (await author.appHistory(room.id)).first,
        allOf(
          containsPair('seq', 3),
          containsPair('restoredFromSeq', 1),
          containsPair('actorId', room.member),
        ),
      );
    },
  );

  test('restoring an old assignment never reassigns a former helper', () async {
    final room = await PlanRoom.create(fixture());
    final author = await room.editor(room.author);
    await author.appSave(room.id, 1, [room.b]);
    await room.removeHelper();
    expect((await author.appPlan(room.id))['revisionSeq'], 2);
    expect(
      await author.applyPlan(restoreTool, room.id, 'restore', restore(2)),
      outcome(3),
    );
    final steps = jsonRows((await author.appPlan(room.id))['steps']);
    expect(steps.map(PlanStepSnapshot.fromJson), [
      room.a.copyWith(assigneeId: () => null),
      room.b,
    ]);
  });

  for (final (code, args) in [
    ('conflict', restore(1)),
    ('revision_not_found', restore(2, from: 99)),
  ]) {
    test(
      'restore returns $code without replacing the current revision',
      () async {
        final room = await PlanRoom.create(fixture(), revisions: 2);
        final helper = await room.editor(room.helper);
        final before = await helper.planEffects();
        expectMcpRefusal(
          await helper.attemptPlan(restoreTool, room.id, 'restore', args),
          code,
        );
        expect(await helper.planEffects(), before);
        final app = await helper.appPlan(room.id);
        expect(app['revisionSeq'], 2);
        expect(jsonRows(app['steps']).first['title'], editedTitle);
      },
    );
  }
});
