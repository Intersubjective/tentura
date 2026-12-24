@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/person_subject.dart';

import '../../support/pg_notification_recorder.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';
import 'mcp_plan_write_fixture.dart';

Future<void>
main() => registerGrantTests('plan actions require approval and charge once', (
  fixture,
) {
  test(
    'retrying the initial assignments or resubmitting them at base zero cannot notify twice',
    () async {
      final room = await PlanRoom.create(fixture(), revisions: 0);
      final author = await room.editor(room.author);
      final helper = await room.viewer(room.helper);
      final member = await room.viewer(room.member);
      final args = draft(0, [room.a.toJson(), room.b.toJson()]);
      final first = await author.applyPlan(saveTool, room.id, 'assign', args);
      expect(first, outcome(1));
      for (final reader in [author, helper, member]) {
        final receipts = await reader.appReceipts(room.id);
        expect(
          receipts.where((r) => r['presentationKey'] == 'plan_change_pending'),
          hasLength(reader == author ? 0 : 1),
          reason: reader.id,
        );
      }
      expect(await author.appHistory(room.id), hasLength(1));
      final after = await author.replaySnapshot();
      expect(after['units'], 1);
      expect(await author.applyPlan(saveTool, room.id, 'assign', args), first);
      expect(await author.replaySnapshot(), after);
      expect(await author.usage(), 1);
      expect(
        await author.applyPlan(saveTool, room.id, 'resubmit', args),
        outcome(1, 'noop'),
      );
      expect(await author.planEffects(), after['effects']);
    },
  );

  for (final tool in planWrites.values) {
    group(tool, () {
      late PlanRoom room;
      late JsonObject args;
      setUp(() async {
        room = await PlanRoom.create(fixture(), revisions: 2);
        args = room.action(tool);
      });
      test(
        'negative-only confirmation protects destructive actions and a retry is charged and logged only once',
        () async {
          final caller = await room.editor(room.helper);
          final before = await caller.planEffects();
          const key = 'operation';
          final confirm = tool == cantTool;
          if (confirm) {
            expect(
              expectConfirmationRequired(
                await caller.attemptPlan(tool, room.id, key, args),
              ),
              key,
            );
            expect(await caller.planEffects(), before);
            expect(await caller.usage(), 0);
          }
          final first = expectApplied(
            await caller.attemptPlan(
              tool,
              room.id,
              key,
              args,
              confirm: confirm,
            ),
          );
          final after = await caller.replaySnapshot();
          expect(after['effects'], isNot(before));
          expect(after['units'], 1);
          final replay = await caller.attemptPlan(
            tool,
            room.id,
            key,
            args,
            confirm: confirm,
          );
          expect(expectApplied(replay), first);
          expect(await caller.replaySnapshot(), after);
          expect(await caller.usage(), 1);
          final changed = switch (tool) {
            saveTool => room.editA('Instead open tomorrow', base: 2),
            restoreTool => restore(2, from: 2),
            doneTool => {...args, 'done': false},
            cantTool => {
              ...args,
              'option': 'handover',
              'toUserId': room.member,
            },
            ackTool => {'upto_seq': 1},
            _ => throw ArgumentError(tool),
          };
          expectMcpRefusal(
            await caller.attemptPlan(
              tool,
              room.id,
              key,
              changed,
              confirm: confirm,
            ),
            'operation_id_reused',
          );
          expect(await caller.replaySnapshot(), after);
          expect(await caller.usage(), 1);
          final log = await fixture().oauth.query(
            '''
SELECT grant_id::text, state FROM public.agent_operation
WHERE tool = @tool AND operation_id = @key''',
            {'tool': tool, 'key': key},
          );
          expect(log.single.toList(), [caller.grant, 'done']);
        },
      );

      test(
        'all-outward approval gates the write and the room refresh, including on retry',
        () async {
          final caller = await room.editor(room.helper, allOutward: true);
          final target = fixture().oauth.target;
          final listener = await Connection.open(
            target.databaseEnv.pgEndpoint,
            settings: target.databaseEnv.pgEndpointSettings,
          );
          addTearDown(listener.close);
          await listener.execute('LISTEN entity_changes');
          final recorder = PgNotificationRecorder(
            listener.channels['entity_changes'],
          );
          addTearDown(recorder.cancel);
          Future<void> barrier(String key) => fixture().oauth.query(
            "SELECT pg_notify('entity_changes',@payload)",
            {
              'payload': jsonEncode({'entity': 'barrier', 'id': key}),
            },
          );
          Future<List<JsonObject>> refreshes() async {
            await recorder.flush(sendBarrier: barrier);
            return recorder.messages
                .where(
                  (m) => m['entity'] == 'beacon_plan' && m['id'] == room.id,
                )
                .toList();
          }

          final before = await caller.planEffects();
          const key = 'approval';
          expect(
            expectConfirmationRequired(
              await caller.attemptPlan(tool, room.id, key, args),
            ),
            key,
          );
          expect(await caller.planEffects(), before);
          expect(await caller.usage(), 0);
          expect(await refreshes(), isEmpty);
          final approved = expectApplied(
            await caller.attemptPlan(tool, room.id, key, args, confirm: true),
          );
          final after = await caller.replaySnapshot();
          expect(after['effects'], isNot(before));
          expect(after['units'], 1);
          final hints = await refreshes();
          expect(hints, isNotEmpty);
          for (final hint in hints) {
            expect(
              hint['user_ids'],
              containsAll([room.author, room.helper, room.member]),
            );
          }
          await recorder.drain(sendBarrier: barrier);
          expect(
            expectApplied(
              await caller.attemptPlan(tool, room.id, key, args, confirm: true),
            ),
            approved,
          );
          expect(await caller.replaySnapshot(), after);
          expect(await caller.usage(), 1);
          expect(await refreshes(), isEmpty);
        },
      );

      test(
        'confirmation cannot override an exhausted outward budget',
        () async {
          final caller = await room.editor(room.helper, allOutward: true);
          final before = await caller.planEffects();
          final key = expectConfirmationRequired(
            await caller.attemptPlan(tool, room.id, 'above-limit', args),
          );
          await fixture().oauth.query(
            '''
INSERT INTO public.agent_budget_usage(grant_id, utc_day, units)
VALUES (@grant::uuid, (now() AT TIME ZONE 'UTC')::date, 200)''',
            {'grant': caller.grant},
          );
          expectMcpRefusal(
            await caller.attemptPlan(tool, room.id, key, args, confirm: true),
            'rate_limited',
          );
          expect(await caller.planEffects(), before);
          expect(await caller.usage(), 200);
        },
      );
    });
  }

  for (final field in ['title', 'description']) {
    test(
      'a private note fragment nested in a step $field always requires explicit approval',
      () async {
        final room = await PlanRoom.create(fixture());
        final author = await room.editor(room.author);
        const excerpt =
            'the caretaker keeps the spare key behind the garden gate';
        await savePrivateNote(
          room.author,
          PersonSubject.user(room.helper),
          'Remember: $excerpt on weekends.',
        );
        final before = await author.planEffects();
        final args = draft(1, [
          {'id': room.a.id, field: 'For the meeting, $excerpt.'},
          {'id': room.b.id},
        ]);
        final key = expectPrivacyRefusal(
          await author.attemptPlan(saveTool, room.id, 'private-step', args),
          privateNoteReason,
          [excerpt],
        );
        expect(await author.planEffects(), before);
        expect(await author.usage(), 0);
        expectApplied(
          await author.attemptPlan(saveTool, room.id, key, args, confirm: true),
        );
        expect(
          jsonRows((await author.appPlan(room.id))['steps']).first[field],
          'For the meeting, $excerpt.',
        );
        expect(await author.usage(), 1);
      },
    );
  }
});
