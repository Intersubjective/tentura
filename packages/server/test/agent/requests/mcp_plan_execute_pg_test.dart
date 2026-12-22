@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/attention/attention_models.dart';

import 'mcp_plan_write_fixture.dart';

Future<void>
main() => registerGrantTests('plan execution tracks progress and pending changes', (
  fixture,
) {
  for (final status in [BeaconStatus.open, BeaconStatus.reviewOpen]) {
    for (final role in ['author', 'assignee', 'other member']) {
      test(
        'the $role can tick once and undo without a revision during ${status.name}',
        () async {
          final room = await PlanRoom.create(fixture());
          if (status != BeaconStatus.open) await room.seedStatus(status);
          final actorId = switch (role) {
            'author' => room.author,
            'assignee' => room.helper,
            _ => room.member,
          };
          final actor = await room.editor(actorId);
          final reader = await room.viewer(
            actorId == room.helper ? room.member : room.helper,
            discussion: true,
          );
          final args = {'step_id': room.a.id, 'done': true};
          await actor.applyPlan(doneTool, room.id, 'tick', args);
          final app = await reader.appPlan(room.id);
          expect(app['revisionSeq'], 1);
          final step = jsonRows(app['steps']).first;
          expect(step['id'], room.a.id);
          expect(DateTime.tryParse(step['doneAt']! as String), isNotNull);
          expect(step['doneById'], actorId);
          final ticks = [
            for (final line in await reader.discussion(room.id))
              if (line['event'] case {
                'semanticMarker': BeaconRoomSemanticMarker.planStepsDone,
                'payload': {'ticks': final Object entries},
              })
                ...jsonRows(entries),
          ];
          expect(ticks.single['stepId'], room.a.id);
          final after = await actor.planEffects();
          await actor.applyPlan(doneTool, room.id, 'tick-again', args);
          expect(await actor.planEffects(), after);
          await actor.applyPlan(doneTool, room.id, 'undo', {
            ...args,
            'done': false,
          });
          final undone = await reader.appPlan(room.id);
          expect(undone['revisionSeq'], 1);
          expect(
            jsonRows(undone['steps']).first,
            allOf(containsPair('doneAt', null), containsPair('doneById', null)),
          );
        },
      );
    }
  }
  for (final removed in [true, false]) {
    test(
      'a ${removed ? 'removed' : 'missing'} step cannot be ticked',
      () async {
        final room = await PlanRoom.create(fixture(), revisions: 3);
        final member = await room.editor(room.member);
        final before = await member.planEffects();
        expectMcpRefusal(
          await member.attemptPlan(doneTool, room.id, 'tick', {
            'step_id': removed ? room.b.id : newPlanStepId(),
            'done': true,
          }),
          'step_unavailable',
        );
        expect(await member.planEffects(), before);
      },
    );
  }

  for (final option in ['reschedule', 'handover', 'chat']) {
    test(
      'cannot make it: $option settles the pending change and notifies the author once',
      () async {
        final room = await PlanRoom.create(fixture());
        final helper = await room.editor(room.helper);
        final author = await room.viewer(room.author);
        final start = DateTime.utc(2030, 1, 11, 12);
        final end = DateTime.utc(2030, 1, 11, 13);
        final args = {
          'step_id': room.a.id,
          'base_revision_seq': 1,
          'option': option,
          if (option == 'reschedule') ...{
            'newStartAt': start.toIso8601String(),
            'newEndAt': end.toIso8601String(),
          },
          if (option == 'handover') 'toUserId': room.member,
        };
        expect(
          (await helper.appPlan(room.id))['viewerPending'],
          containsPair('fromSeq', 1),
        );
        // Count actual notices as well as their app projection: the history
        // must not hide a second occurrence for the same action.
        Future<List<String>> noticeRecipients() async {
          final rows = await fixture().oauth.query(
            '''
SELECT receipt.account_id
FROM public.notification_outbox AS receipt
JOIN public.attention_occurrence AS event ON event.id = receipt.occurrence_id
WHERE receipt.beacon_id = @request AND event.event_type = @eventType
''',
            {
              'request': room.id,
              'eventType': AttentionEventType.planCantMake.name,
            },
          );
          return [for (final row in rows) row.single! as String];
        }

        expect(await noticeRecipients(), isEmpty);
        final lines = await helper.rows('beacon_room_message');
        final seq = option == 'chat' ? 1 : 2;
        final response = await helper.confirmedPlan(
          cantTool,
          room.id,
          'cant-$option',
          args,
        );
        expect(
          expectApplied(response)['structuredContent'],
          containsPair('revisionSeq', seq),
        );
        final app = await helper.appPlan(room.id);
        expect(app['revisionSeq'], seq);
        expect(app, containsPair('viewerPending', null));
        expect(
          (await helper.obligations(room.id)).map((o) => o['kind']),
          isNot(contains('planChangePending')),
        );
        expect(await author.appHistory(room.id), hasLength(seq));
        final expected = switch (option) {
          'reschedule' => room.a.copyWith(
            startAt: () => start,
            endAt: () => end,
          ),
          'handover' => room.a.copyWith(assigneeId: () => room.member),
          _ => room.a,
        };
        expect(jsonRows(app['steps']).map(PlanStepSnapshot.fromJson), [
          expected,
          room.b,
        ]);
        if (option == 'chat') {
          expect(await helper.rows('beacon_room_message'), lines);
        }
        expect(await noticeRecipients(), [room.author]);
        final notices = await author.appReceipts(room.id);
        expect(
          notices.where((r) => r['presentationKey'] == 'plan_cant_make'),
          hasLength(1),
        );
      },
    );
  }

  for (final stale in [false, true]) {
    test(
      'cannot make it rejects ${stale ? 'a step changed since the caller read it' : 'a non-assignee'} without effects',
      () async {
        final room = await PlanRoom.create(fixture(), revisions: stale ? 2 : 1);
        final caller = await room.editor(stale ? room.helper : room.member);
        final before = await caller.planEffects();
        expectMcpRefusal(
          await caller.confirmedPlan(cantTool, room.id, 'cant', {
            'step_id': room.a.id,
            'base_revision_seq': 1,
            'option': 'chat',
          }),
          'plan_action_stale',
        );
        expect(await caller.planEffects(), before);
      },
    );
  }

  test(
    'acknowledging the assignment clears only the pending change and keeps the untimed step turn',
    () async {
      final room = await PlanRoom.create(fixture());
      final member = await room.editor(room.member);
      await room.tick();
      Future<void> checkTurn({required bool pending}) async {
        final app = await member.appPlan(room.id);
        expect(app['revisionSeq'], 1);
        expect(
          app,
          containsPair(
            'viewerPending',
            pending ? containsPair('fromSeq', 1) : isNull,
          ),
        );
        final obligations = await member.obligations(room.id);
        expect(
          obligations.map((o) => (o['kind'], o['stepId'])),
          unorderedEquals([
            if (pending) ('planChangePending', null),
            ('planStepTurn', room.b.id),
          ]),
        );
      }

      await checkTurn(pending: true);
      await member.applyPlan(ackTool, room.id, 'ack-assignment', {
        'upto_seq': 1,
      });
      await checkTurn(pending: false);
    },
  );

  test(
    'acknowledging a revision keeps the due step and never settles a later change',
    () async {
      final room = await PlanRoom.create(fixture());
      final helper = await room.editor(room.helper);
      final author = await room.viewer(room.author);
      Future<void> checkPending(int seq, int? from) async {
        final pending = from == null ? isNull : containsPair('fromSeq', from);
        final current = await helper.plan(room.id);
        expect(current, containsPair('viewerPending', pending));
        expect(current['revisionSeq'], seq);
        expect(
          jsonRows((await helper.history(room.id))['items']).first['seq'],
          seq,
        );
        expect((await helper.detail(room.id, seq))['seq'], seq);
        expect(
          (await helper.obligations(
            room.id,
          )).map((o) => (o['kind'], o['stepId'])),
          unorderedEquals([
            if (from != null) ('planChangePending', null),
            ('planStepDue', room.a.id),
          ]),
        );
        expect(
          await helper.appPlan(room.id),
          containsPair('viewerPending', pending),
        );
      }

      await checkPending(1, 1);
      await helper.applyPlan(ackTool, room.id, 'ack', {'upto_seq': 1});
      await checkPending(1, null);
      await author.appSave(room.id, 1, [
        room.a.copyWith(startAt: () => DateTime.utc(2020, 1, 10, 8)),
        room.b,
      ]);
      await checkPending(2, 2);
      await helper.applyPlan(ackTool, room.id, 'old-ack', {'upto_seq': 1});
      await checkPending(2, 2);
    },
  );
});
