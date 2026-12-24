@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_plan_write_fixture.dart';

const nine = '2030-01-10T09:00:00Z';
const ten = '2030-01-10T10:00:00Z';

Future<void> main() => registerGrantTests(
  'plan saves preserve draft fields and validate step changes',
  (fixture) {
    test(
      'the author assigns two steps with an optional time window and a revision comment',
      () async {
        final room = await PlanRoom.create(fixture(), revisions: 0);
        final author = await room.editor(room.author);
        final reader = await room.viewer(room.helper);
        final a = {
          'id': room.a.id,
          'title': 'Unlock',
          'description': 'Use the side door',
          'assigneeId': room.helper,
          'startAt': nine,
          'endAt': ten,
        };
        const comment = 'Prepare the library';
        expect(
          await author.applyPlan(
            saveTool,
            room.id,
            'create-plan',
            draft(0, [a, room.b.toJson()], comment: comment),
          ),
          outcome(1),
        );
        final plan = await reader.appPlan(room.id);
        expect(plan['revisionSeq'], 1);
        final steps = jsonRows(plan['steps']);
        expect(steps.map(PlanStepSnapshot.fromJson), [
          PlanStepSnapshot.fromJson(a),
          room.b,
        ]);
        expect(
          (await reader.appHistory(room.id)).single,
          allOf(containsPair('seq', 1), containsPair('comment', comment)),
        );
      },
    );

    for (final problem in [
      'duplicate id',
      'blank title',
      'inverted time window',
      '101 steps',
    ]) {
      test('a draft with $problem cannot create a Plan', () async {
        final room = await PlanRoom.create(fixture(), revisions: 0);
        final author = await room.editor(room.author);
        final step = room.b.toJson();
        final steps = switch (problem) {
          'duplicate id' => [
            step,
            {...step, 'title': 'Another task'},
          ],
          'blank title' => [
            {...step, 'title': '  '},
          ],
          'inverted time window' => [
            {...step, 'startAt': ten, 'endAt': nine},
          ],
          _ => [
            for (var i = 0; i < 101; i++)
              {'id': newPlanStepId(), 'title': 'Task $i'},
          ],
        };
        expectMcpRefusal(
          await author.attemptPlan(
            saveTool,
            room.id,
            'invalid-draft',
            draft(0, steps),
          ),
          'invalid_plan',
        );
        final app = await author.appPlan(room.id);
        expect(app['revisionSeq'], 0);
        expect(app['steps'], isEmpty);
        expect(await author.appHistory(room.id), isEmpty);
      });
    }

    test(
      'a complete draft moves, retitles, unassigns and removes steps without rewriting omitted text',
      () async {
        final room = await PlanRoom.create(fixture(), revisions: 0);
        final author = await room.editor(room.author);
        final a = room.a.copyWith(
          title: 'Unlock',
          startAt: () => null,
          endAt: () => null,
        );
        final b = room.b.copyWith(title: originalTitle);
        final c = PlanStepSnapshot(id: newPlanStepId(), title: 'Sweep');
        await author.appSave(room.id, 0, [a, b, c]);
        final original = jsonRows((await author.appPlan(room.id))['steps']);
        final liveB = PlanStepSnapshot.fromJson(original[1]);
        expect(liveB.id, b.id);
        final edit = draft(1, [
          {'id': b.id},
          {'id': a.id, 'title': 'New', 'assigneeId': null},
        ]);
        expect(
          await author.applyPlan(saveTool, room.id, 'reorder', edit),
          outcome(2),
        );
        final plan = await author.appPlan(room.id);
        expect(plan['revisionSeq'], 2);
        expect(jsonRows(plan['steps']).map(PlanStepSnapshot.fromJson), [
          liveB,
          a.copyWith(title: 'New', assigneeId: () => null),
        ]);
        // The read tools sanitize titles. Check the persisted revision directly
        // through the app to catch a lossy read/modify/write of the omitted B.
        final saved = await author.appPlan(
          room.id,
          field: 'beaconPlanRevision',
          seq: 2,
        );
        final storedB = jsonRows(saved['steps']).first;
        expect(storedB['title'], originalTitle);
        expect(PlanStepSnapshot.fromJson(storedB), b);
        final revision = (await author.appHistory(room.id)).first;
        expect(revision['seq'], 2);
        expect(
          jsonRows(revision['changes']).map((c) => (c['stepId'], c['op'])),
          containsAll([
            (a.id, 'retitled'),
            (a.id, 'reassigned'),
            (a.id, 'moved'),
            (c.id, 'removed'),
          ]),
        );
        final times = draft(2, [
          {'id': b.id, 'startAt': '2030-01-10T11:00:00Z'},
          {'id': a.id, 'startAt': nine},
        ]);
        expect(
          await author.applyPlan(saveTool, room.id, 'set-times', times),
          outcome(3),
        );
        final sorted = jsonRows((await author.appPlan(room.id))['steps']);
        expect(
          sorted.map(
            (s) => (s['id'], DateTime.parse(s['startAt']! as String).toUtc()),
          ),
          [
            (a.id, DateTime.utc(2030, 1, 10, 9)),
            (b.id, DateTime.utc(2030, 1, 10, 11)),
          ],
        );
      },
    );

    test(
      'explicit null clears both times while omitted fields survive',
      () async {
        final room = await PlanRoom.create(fixture());
        final member = await room.editor(room.member);
        expect(
          await member.applyPlan(
            saveTool,
            room.id,
            'clear-times',
            draft(1, [
              {'id': room.a.id, 'startAt': null, 'endAt': null},
              {'id': room.b.id},
            ]),
          ),
          outcome(2),
        );
        final steps = jsonRows((await member.appPlan(room.id))['steps']);
        expect(steps.map(PlanStepSnapshot.fromJson), [
          room.a.copyWith(startAt: () => null, endAt: () => null),
          room.b,
        ]);
      },
    );

    test(
      'twenty app revisions in sixty seconds block agent edits until the oldest leaves the window',
      () async {
        final room = await PlanRoom.create(fixture(), revisions: 20);
        final author = await room.editor(room.author);
        final before = await author.planEffects();
        expectMcpRefusal(
          await author.attemptPlan(
            saveTool,
            room.id,
            'over-limit',
            draft(20, [
              {'id': room.a.id, 'title': 'Later'},
            ]),
          ),
          'rate_limited',
        );
        expect(await author.planEffects(), before);
        // Age one revision instead of waiting a minute. The same author now
        // has nineteen revisions inside the sixty-second window.
        final aged = await fixture().oauth.query(
          '''
UPDATE public.beacon_plan_revision
SET created_at = now() - interval '61 seconds'
WHERE beacon_id = @request AND seq = 1 AND actor_id = @author
RETURNING seq
''',
          {'request': room.id, 'author': room.author},
        );
        expect(aged.single.single, 1);
        expect(
          await author.applyPlan(
            saveTool,
            room.id,
            'within-limit',
            draft(20, [
              {'id': room.a.id, 'title': 'Later'},
            ]),
          ),
          outcome(21),
        );
        expect((await author.appPlan(room.id))['revisionSeq'], 21);
      },
    );
  },
);
