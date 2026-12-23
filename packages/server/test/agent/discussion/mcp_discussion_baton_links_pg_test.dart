@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/plan/plan.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_fact_card_consts.dart';
import 'package:tentura_server/domain/use_case/beacon_fact_card_case.dart';
import 'package:tentura_server/domain/use_case/beacon_plan_case.dart';
import 'package:tentura_server/utils/id.dart';

import 'mcp_discussion_baton_fixture.dart';

Future<void> main() => BatonRoom.register('baton_links', (fixture) {
  for (final cancel in [false, true]) {
    test(
      '${cancel ? 'cancelling' : 'taking'} a reply keeps both Facts and Plan steps intact',
      () async {
        final room = fixture();
        final author = room.author;
        final step = PlanStepSnapshot(
          id: newPlanStepId(),
          title: 'Collect the keys',
        );
        final saved = await getIt<BeaconPlanCase>().save(
          actorId: room.organizer,
          beaconId: room.request,
          baseSeq: 0,
          stepsJson: PlanSnapshot([step]).encode(),
        );
        expect(saved.revisionSeq, 1);
        Future<void> checkPlan(String? link) async {
          final plan = readToolOutput(await author.readRoom(plan: true));
          expect(plan['revisionSeq'], 1);
          expect(jsonRows(plan['steps']).map((s) => s['id']), [step.id]);
          final links = plan['links']! as JsonObject;
          expect(links['items'], [
            if (link != null) {'kind': 'baton', 'messageId': link},
          ]);
          expect(links['nextCursor'], isNull);
        }

        Future<String> pin(String message, String fact) async {
          final result = await getIt<BeaconFactCardCase>().pin(
            beaconId: room.request,
            userId: room.organizer,
            sourceMessageId: message,
            visibility: BeaconFactCardVisibilityBits.room,
            factText: fact,
          );
          return result['id']! as String;
        }

        await checkPlan(null);
        final source = await author.humanMessage(
          'The van is available on Friday.',
          other: true,
        );
        final original = await pin(source, 'Van available');
        final baton = await room.create(
          fields: {...room.proposal, 'body': '', 'reply_to_message_id': source},
        );
        expect(
          (await author.message(baton.message))['replyTo'],
          containsPair('messageId', source),
        );
        final pinned = await pin(baton.message, 'Need a driver');
        expect(pinned, isNot(original));
        Future<void> checkLinks(String status) async {
          final message = await author.message(baton.message);
          expect(message['replyTo'], containsPair('messageId', source));
          expect(message['linkedFactCardId'], pinned);
          expect((await author.message(source))['linkedFactCardId'], original);
          expect((await author.view(baton))['status'], status);
          await checkPlan(status == 'cancelled' ? null : baton.message);
        }

        await checkLinks('collecting');
        expectPerformed(
          await author.act('baton_update', 'clarify', {
            ...room.proposal,
            'baton_id': baton.id,
          }),
        );
        await checkLinks('collecting');
        await room.a.answer(baton);
        await checkLinks('collecting');
        if (cancel) {
          expectPerformed(
            await author.act('baton_cancel', 'cancel', {'baton_id': baton.id}),
          );
        } else {
          expectPerformed(
            await author.act('baton_select', 'choose', {
              'baton_id': baton.id,
              'user_id': room.a.caller,
            }),
          );
        }
        await checkLinks(cancel ? 'cancelled' : 'taken');
      },
    );
  }

  test(
    'a reply cannot point into another admitted room or at a missing message',
    () async {
      final room = fixture();
      final other = DiscussionPgFixture(
        room.author.data,
        room.organizer,
        await room.people.createRequest(room.organizer, 'Other trip'),
      );
      await other.admitCaller();
      final foreign = await other.humanMessage('Van available');
      for (final (label, target) in [
        ('foreign', foreign),
        ('missing', generateId('R')),
      ]) {
        await room.refuse(room.author, 'baton_create', label, {
          ...room.proposal,
          'reply_to_message_id': target,
        });
      }
    },
  );
});
