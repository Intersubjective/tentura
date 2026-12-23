@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../discussion/mcp_discussion_actions_pg_fixture.dart';
import '../discussion/mcp_discussion_pg_fixture.dart';
import 'mcp_request_reuse_fixture.dart';

const _discussion = 'The caretaker opens at nine';
const _question = 'Is there a lift?';

/// A Request in use: described in full, with a helper, an offer, a forward
/// and messages in both its Discussion and its Questions.
Future<({String id, String helper})> _busyRequest(
  Lifecycle f, {
  required bool deadline,
}) async {
  final id = await f.seed();
  await f.api.oauth.query(
    '''
UPDATE public.beacon SET context = 'gardening', tags = 'books,moving',
  needs = 'transport,physical_help', primary_need_slug = 'physical_help',
  lat = 52.5, long = 13.4,
  start_at = CASE WHEN @deadline THEN NULL ELSE '2027-03-06T09:00Z'::timestamptz END,
  end_at = '2027-03-06T18:00Z',
  deadline_date = CASE WHEN @deadline THEN '2027-03-06'::date END
WHERE id = @id
''',
    {'id': id, 'deadline': deadline},
  );
  final helper = (await f.data.admitCommitters(id, count: 1)).single;
  final room = DiscussionPgFixture(f.data, f.author.id, id);
  await room.humanMessage(_discussion);
  await room.organizerQuestion(await room.openQuestions(), _question);
  return (id: id, helper: helper);
}

/// The notifications and inbox entries each of [people] has, as complete JSON.
Future<Map<String, List<Object?>>> _notices(
  Lifecycle f,
  List<String> people,
) async => {
  for (final person in people)
    person: [
      for (final row in await f.api.oauth.query(
        '''
SELECT to_jsonb(n)::text FROM public.notification_outbox n WHERE account_id = @id
UNION ALL
SELECT to_jsonb(i)::text FROM public.inbox_item i WHERE user_id = @id
ORDER BY 1
''',
        {'id': person},
      ))
        row.single,
    ],
};

Future<void> main() => lifecycleTests('request_reuse', (fixture) {
  for (final deadline in [false, true]) {
    test(
      'a reader gets a private draft of the content without the ${deadline ? 'deadline' : 'time window'}, room, people or notifications',
      () async {
        final f = fixture();
        final (id: source, :helper) = await _busyRequest(
          f,
          deadline: deadline,
        );
        final reader = await f.reader(source);
        final caller = await writer(
          f.api,
          reader.id,
          scopes: ['requests.write'],
        );
        final before = await requestRows(f, source);
        for (final table in [
          'beacon_room_message',
          'beacon_participant',
          'beacon_help_offer',
          'beacon_forward_edge',
          'coordination_item',
        ]) {
          expect(before[table], isNotEmpty, reason: 'seeded $table');
        }
        final people = [f.author.id, helper, reader.id];
        final notices = await _notices(f, people);
        for (final person in [f.author.id, helper]) {
          expect(notices[person], isNotEmpty, reason: 'seeded notices');
        }
        // Whole tables, so a notice to anybody else would show as well.
        final outward = await caller.privateBoundary();
        final reused = await caller.reuse(source);
        expect(reused.facts, isEmpty);

        final original = await f.app(source);
        final draft = await caller.childInApp(reused.id);
        expect(draft.author.id, caller.id);
        expect(draft.status, BeaconStatus.draft);
        expect(draft.publishedAt, isNull);
        expect(draft.title, original.title);
        expect(draft.description, original.description);
        expect(draft.needs, {'transport', 'physical_help'});
        expect(draft.primaryNeedSlug, 'physical_help');
        expect(draft.tags, {'books', 'moving'});
        expect(draft.context, 'gardening');
        expect(draft.coordinates?.lat, 52.5);
        expect(draft.coordinates?.long, 13.4);
        expect(draft.lineageParentBeaconId, source);
        expect(original.endAt, isNotNull);
        expect(draft.startAt, isNull);
        expect(draft.endAt, isNull);
        expect(draft.deadlineDate, isNull);

        final rows = await requestRows(f, reused.id);
        for (final table in [...rows.keys]..remove('beacon')) {
          expect(rows[table], isEmpty, reason: '$table of the draft');
        }
        expect(await f.author.canSee(reused.id), isFalse);
        expect(await _notices(f, people), notices);
        expect(await caller.privateBoundary(), outward);
        expect(await requestRows(f, source), before);
      },
    );
  }

  test(
    'a retry returns the same draft; another source, Plan choice, step time or Fact list cannot reuse the operation',
    () async {
      final f = fixture();
      final source = await f.seed();
      final other = await f.seed();
      final fact = await pinFact(source, f.author.id, 'Ring the bell');
      final step = PlanStepSnapshot(id: newPlanStepId(), title: 'Collect keys');
      await saveAppPlan(source, f.author.id, [step]);
      JsonObject at(String hour) => {
        'step_times': [
          {
            'step_id': step.id,
            'start_at': '2027-05-01T$hour:00:00Z',
            'end_at': '2027-05-01T20:00:00Z',
          },
        ],
      };
      final extra = {
        'copy_plan': true,
        ...at('09'),
        'fact_ids': [fact],
      };
      final first = await f.author.reuse(source, extra: extra);
      expect(first.facts, [fact]);
      final saved = await workEffects(f);
      final retry = await f.author.reuse(source, extra: extra);
      expect(retry.id, first.id);
      expect(retry.facts, first.facts);
      expect(await workEffects(f), saved);
      final drafts = await f.api.oauth.query(
        'SELECT id FROM public.beacon WHERE stored_lineage_parent_beacon_id = @id',
        {'id': source},
      );
      expect(drafts.single.single, first.id);
      for (final (id, change) in [
        (other, extra),
        (
          source,
          {
            'fact_ids': [fact],
          },
        ),
        (source, {...extra, ...at('10')}),
        (source, {...extra, 'fact_ids': <String>[]}),
      ]) {
        expectMcpRefusal(
          await f.author.call(reuseTool, reuseInput(id, extra: change)),
          'operation_id_reused',
        );
        expect(await workEffects(f), saved);
      }
    },
  );

  test(
    'a rerun after a crash that lost the recorded answer finds the saved draft',
    () async {
      final f = fixture();
      final source = await f.seed();
      final extra = {
        'fact_ids': [await pinFact(source, f.author.id, 'Ring the bell')],
      };
      final first = await f.author.reuse(source, extra: extra);
      // The draft commits before the operation's answer is recorded.
      await f.api.oauth.query('DELETE FROM public.agent_operation', {});
      final rerun = await f.author.reuse(source, extra: extra);
      expect(rerun.id, first.id);
      expect(rerun.facts, first.facts);
      final drafts = await f.api.oauth.query(
        'SELECT id FROM public.beacon WHERE stored_lineage_parent_beacon_id = @id',
        {'id': source},
      );
      expect(drafts.single.single, first.id);
    },
  );
});
