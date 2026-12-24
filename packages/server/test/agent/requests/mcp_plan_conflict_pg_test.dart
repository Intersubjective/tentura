@Tags(['pg', 'repo-files', 'multi-connection'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'mcp_plan_write_fixture.dart';

Future<void>
main() => registerGrantTests('plan saves report competing revisions', (
  fixture,
) {
  late PlanRoom room;
  late KnowledgeViewer author;
  late KnowledgeViewer helper;
  setUp(() async {
    room = await PlanRoom.create(fixture());
    author = await room.editor(room.author);
    helper = await room.editor(room.helper);
  });

  Future<void> retitleInApp() => author.appSave(room.id, 1, [
    room.a.copyWith(title: editedTitle),
    room.b,
  ]);

  test(
    'disjoint app and agent edits merge with the competing step and author identified',
    () async {
      await retitleInApp();
      final result = await helper.applyPlan(
        saveTool,
        room.id,
        'retitle-b',
        draft(1, [
          {'id': room.a.id},
          {'id': room.b.id, 'title': 'Count the books'},
        ]),
      );
      expect(result, outcome(3, 'merged'));
      expect(result['theirStepIds'], [room.a.id]);
      expect(result['theirActorIds'], [room.author]);
      final app = await author.appPlan(room.id);
      expect(app['revisionSeq'], 3);
      expect(jsonRows(app['steps']).map(PlanStepSnapshot.fromJson), [
        room.a.copyWith(title: editedTitle),
        room.b.copyWith(title: 'Count the books'),
      ]);
    },
  );

  test(
    'a conflicting title writes nothing until the helper rereads and reapplies on the current revision',
    () async {
      await retitleInApp();
      const title = 'Open at noon';
      final before = await helper.planEffects();
      final conflict = expectMcpRefusal(
        await helper.attemptPlan(
          saveTool,
          room.id,
          'retitle-a',
          room.editA(title),
        ),
        'conflict',
      );
      expect(conflict['revisionSeq'], 2);
      expect(conflict['stepIds'], [room.a.id]);
      expect(await helper.planEffects(), before);
      final latest = await helper.plan(room.id);
      expect(latest['revisionSeq'], 2);
      expect(jsonRows(latest['steps']).first['title'], readText(editedTitle));
      expect(
        jsonRows((await author.appPlan(room.id))['steps']).first['title'],
        editedTitle,
      );
      expect(
        await helper.applyPlan(
          saveTool,
          room.id,
          'reapply-a',
          room.editA(title, base: latest['revisionSeq']! as int),
        ),
        outcome(3),
      );
      final app = await author.appPlan(room.id);
      expect(app['revisionSeq'], 3);
      expect(jsonRows(app['steps']).first['title'], title);
    },
  );

  test(
    'simultaneous competing titles commit only the winner and return one conflict',
    () async {
      const titles = ['Morning shift', 'Evening shift'];
      final replies = await Future.wait([
        author.attemptPlan(
          saveTool,
          room.id,
          'morning',
          room.editA(titles.first),
        ),
        helper.attemptPlan(
          saveTool,
          room.id,
          'evening',
          room.editA(titles.last),
        ),
      ]);
      final results = replies.map(requireResult).toList();
      final winner = results.indexWhere((r) => r['isError'] != true);
      expect(winner, isNonNegative);
      expect(results[winner]['structuredContent'], outcome(2));
      final conflict = expectMcpRefusal(replies[1 - winner], 'conflict');
      expect(conflict['revisionSeq'], 2);
      expect(conflict['stepIds'], [room.a.id]);
      expect((await author.appHistory(room.id)).map((r) => r['seq']), [2, 1]);
      expect(
        jsonRows((await author.appPlan(room.id))['steps']).first['title'],
        titles[winner],
      );
    },
  );

  test('a base revision ahead of the Plan conflicts without a write', () async {
    final before = await helper.planEffects();
    expectMcpRefusal(
      await helper.attemptPlan(
        saveTool,
        room.id,
        'future-base',
        room.editA('Open at noon', base: 2),
      ),
      'conflict',
    );
    expect(await helper.planEffects(), before);
  });
}, connections: 4);
