@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/room_baton_case.dart';

import 'mcp_plan_write_fixture.dart';

Future<void>
main() => registerGrantTests('plan edits preserve links and isolate requests', (
  fixture,
) {
  test(
    'an obligation still opens the same step after reorder and restore with child and Baton links intact',
    () async {
      final room = await PlanRoom.create(fixture());
      final child = await room.child(1, recipient: room.helper);
      final baton = await getIt<RoomBatonCase>().create(
        actorId: room.author,
        beaconId: room.id,
        text: 'Collect the keys',
        candidates: [(userId: room.helper, tier: 1)],
      );
      final author = await room.editor(room.author);
      final reader = await room.viewer(room.helper, discussion: true);
      final links = (await reader.plan(room.id))['links']! as JsonObject;
      expect(
        links['items'],
        unorderedEquals([
          allOf(containsPair('kind', 'child'), containsPair('id', child)),
          allOf(
            containsPair('kind', 'baton'),
            containsPair('messageId', baton.messageId),
          ),
        ]),
      );
      final due = (await reader.obligations(
        room.id,
      )).singleWhere((o) => o['kind'] == 'planStepDue');
      final id = due['stepId']! as String;
      expect(id, room.a.id);
      Future<void> check(List<String> order, String title) async {
        final plan = await reader.plan(room.id);
        expect(plan['links'], links);
        expect(jsonRows(plan['steps']).map((s) => s['id']), order);
        final due = (await reader.obligations(
          room.id,
        )).singleWhere((o) => o['kind'] == 'planStepDue');
        expect(due['stepId'], id);
        final selected = await reader.plan(room.id, step: id);
        expect(
          jsonRows(selected['steps']).single,
          allOf(containsPair('id', id), containsPair('title', planText(title))),
        );
      }

      expect(
        await author.applyPlan(
          saveTool,
          room.id,
          'move-step',
          draft(1, [
            {'id': room.b.id},
            {'id': id, 'title': editedTitle},
          ]),
        ),
        outcome(2),
      );
      await check([room.b.id, id], editedTitle);
      expect(
        await author.applyPlan(restoreTool, room.id, 'restore', restore(2)),
        outcome(3),
      );
      await check([id, room.b.id], originalTitle);
    },
  );

  group('Request boundaries for a caller who owns both Plans', () {
    late PlanRoom room;
    late KnowledgeViewer author;
    late String foreign;
    setUp(() async {
      room = await PlanRoom.create(fixture());
      author = await room.editor(room.author);
      final other = await room.child(1);
      foreign = newPlanStepId();
      await author.appSave(other, 0, [
        PlanStepSnapshot(
          id: foreign,
          title: 'Child task',
          assigneeId: room.author,
        ),
      ]);
      expect(
        jsonRows((await author.appPlan(other))['steps']).single['id'],
        foreign,
      );
    });
    for (final malformed in [true, false]) {
      test(
        'a new step cannot use ${malformed ? 'a malformed id' : 'another Request’s id'}',
        () async {
          final before = await author.planEffects();
          final response = await author.attemptPlan(
            saveTool,
            room.id,
            'append',
            draft(1, [
              {'id': room.a.id},
              {'id': room.b.id},
              {'id': malformed ? 'PSbad' : foreign, 'title': 'New task'},
            ]),
          );
          expectMcpRefusal(response, 'invalid_plan');
          expect(await author.planEffects(), before);
        },
      );
    }
    for (final tool in [doneTool, cantTool]) {
      test(
        '$tool cannot distinguish a foreign step from an unknown one or mutate either Plan',
        () async {
          final before = await author.planEffects();
          final args = {
            'step_id': foreign,
            if (tool == doneTool)
              'done': true
            else ...{
              'base_revision_seq': 1,
              'option': 'chat',
            },
          };
          final send = tool == doneTool
              ? author.attemptPlan
              : author.confirmedPlan;
          final denied = await send(tool, room.id, 'foreign', args);
          final missing = await send(tool, room.id, 'missing', {
            ...args,
            'step_id': newPlanStepId(),
          });
          expectMcpRefusal(denied, 'step_unavailable');
          expect(denied.bodyBytes, missing.bodyBytes);
          expect(await author.planEffects(), before);
        },
      );
    }
  });
});
