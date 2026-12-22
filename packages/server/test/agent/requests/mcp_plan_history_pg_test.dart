@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';

import 'mcp_plan_fixture.dart';

Future<void> main() => registerGrantTests('plan_history', (fixture) {
  test(
    'history resumes below the last revision even after a new edit',
    () async {
      final room = await PlanRoom.create(fixture(), revisions: 3);
      final reader = await room.viewer(room.helper);
      final app = await reader.appPlan(room.id, field: 'beaconPlanRevisions');
      final revisions = jsonRows(app['items']);
      expect(revisions.map((row) => row['seq']), [3, 2, 1]);
      final first = await reader.history(room.id, limit: 2);
      expect(first['items'], hasLength(2));
      expect(first['items'], planProjection(revisions.take(2).toList()));
      final cursor = more(first);
      await room.save(4);
      final last = await reader.history(room.id, limit: 2, cursor: cursor);
      expect(last['items'], hasLength(1));
      expect(last['items'], planProjection([revisions.last]));
      expect(last, containsPair('nextCursor', null));
      expect(
        jsonRows(
          (await reader.history(room.id, limit: 1))['items'],
        ).single['seq'],
        4,
      );
    },
  );

  test(
    'history defaults to fifty and returns at most one hundred revisions per page',
    () async {
      final room = await PlanRoom.create(fixture());
      // Rotate real editors to stay within the per-person edit quota.
      for (var seq = 2; seq <= 101; seq += 20) {
        final editor = await room.offer.volunteer('Editor $seq', admit: true);
        for (var i = seq; i < seq + 20; i++) {
          await room.save(i, actor: editor);
        }
      }
      final reader = await room.viewer(room.author);
      for (final limit in [null, 100]) {
        final page = await reader.history(room.id, limit: limit);
        expect(
          jsonRows(page['items']).map((item) => item['seq']),
          List.generate(limit ?? 50, (i) => 101 - i),
        );
        more(page);
        expect(
          page.keys,
          isNot(
            anyElement(isIn(['total', 'count', 'hasMore', 'nextBeforeSeq'])),
          ),
        );
      }
    },
  );

  for (final limit in [0, 101]) {
    test(
      'history and links reject page size $limit rather than clamping it',
      () async {
        final room = await PlanRoom.create(fixture());
        final reader = await room.viewer(room.author);
        final history = await reader.call(revisionsTool, {
          'request_id': room.id,
          'limit': limit,
        });
        final links = await reader.call(planTool, {
          'request_id': room.id,
          'links_limit': limit,
        });
        expectInvalidPage(history);
        expectInvalidPage(links);
      },
    );
  }

  test(
    'an older snapshot keeps the original title and subsequently removed step',
    () async {
      final room = await PlanRoom.create(fixture(), revisions: 3);
      final reader = await room.viewer(room.member);
      final app = await reader.appPlan(
        room.id,
        field: 'beaconPlanRevision',
        seq: 1,
      );
      final original = jsonRows(app['steps']);
      expect(original.first['title'], originalTitle);
      expect(original.last['id'], room.b.id);
      final old = await reader.detail(room.id, 1);
      expectProjection(old, app, ['seq', 'kind', 'createdAt', 'steps']);
      final now = jsonRows((await reader.plan(room.id))['steps']).single;
      expect(now['id'], room.a.id);
      expect(now['title'], readText(editedTitle));
    },
  );

  test(
    'a nonexistent revision cannot fall back to the current snapshot',
    () async {
      final room = await PlanRoom.create(fixture());
      final reader = await room.viewer(room.author);
      expectNoStep(
        await reader.call(revisionTool, {'request_id': room.id, 'seq': 2}),
        room,
      );
    },
  );

  test(
    'Discussion revision events resolve changes including removals against the correct snapshots',
    () async {
      final room = await PlanRoom.create(fixture(), revisions: 3);
      final reader = await room.viewer(room.helper, discussion: true);
      final events = await _events(
        reader,
        room.id,
        BeaconRoomSemanticMarker.planRevised,
      );
      expect(events.map((e) => e['revisionSeq']), unorderedEquals([1, 2, 3]));
      final removed = <Object?>[];
      for (final event in events) {
        final seq = event['revisionSeq']! as int;
        final snapshot = await reader.detail(room.id, seq);
        expect(snapshot['seq'], seq);
        expectProjection(
          snapshot,
          await reader.appPlan(room.id, field: 'beaconPlanRevision', seq: seq),
          ['seq', 'kind', 'createdAt', 'steps'],
        );
        final changes = jsonRows(event['changes']);
        expect(changes, isNotEmpty);
        for (final change in changes) {
          final deleted = change['op'] == 'removed';
          if (deleted) removed.add(change['stepId']);
          final source = deleted
              ? await reader.detail(room.id, seq - 1)
              : snapshot;
          expect(
            jsonRows(source['steps']).map((s) => s['id']),
            contains(change['stepId']),
          );
        }
      }
      expect(removed, [room.b.id]);
    },
  );

  test('a Discussion tick opens exactly the completed step', () async {
    final room = await PlanRoom.create(fixture());
    await room.tick();
    final reader = await room.viewer(room.member, discussion: true);
    final event = (await _events(
      reader,
      room.id,
      BeaconRoomSemanticMarker.planStepsDone,
    )).single;
    final id = jsonRows(event['ticks']).single['stepId']! as String;
    expect(id, room.a.id);
    final result = await reader.plan(room.id, step: id);
    expect(
      jsonRows(result['steps']).single,
      allOf(
        containsPair('id', id),
        containsPair('doneAt', isNotNull),
        containsPair('doneById', room.helper),
      ),
    );
  });
});

Future<List<JsonObject>> _events(
  KnowledgeViewer reader,
  String request,
  int marker,
) async => [
  for (final message in await reader.discussion(request))
    if (message['event'] case {
      'semanticMarker': final int value,
      'payload': final JsonObject payload,
    } when value == marker)
      payload,
];
