@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_child_fixture.dart';
import 'mcp_request_draft_pg_fixture.dart' show fullDraft, windowTiming;

Future<void> main() => lifecycleTests('child_creation', (fixture) {
  test(
    'an admitted helper saves a private timed draft without notifying or admitting anyone',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final helperId = (await f.data.admitCommitters(parent, count: 1)).single;
      final helper = await writer(f.api, helperId, scopes: ['requests.write']);
      final reader = await f.reader(parent);
      final before = await helper.privateBoundary();
      final messages = await helper.rows('beacon_room_message');
      final args = {...childInput(parent), ...fullDraft(timing: windowTiming)};
      final result = await helper.createDraft(args);
      final id = result['request_id']! as String;
      final draft = await helper.childInApp(id);
      expect(draft.id, id);
      expect(draft.parentBeaconId, parent);
      expect(draft.author.id, helper.id);
      expect(draft.status, BeaconStatus.draft);
      expect(draft.publishedAt, isNull);
      expect(draft.title, args['title']);
      expect(draft.description, args['description']);
      expect(draft.needs, unorderedEquals(args['needs']! as List<Object?>));
      expect(draft.primaryNeedSlug, args['primary_need']);
      expect(draft.startAt?.toUtc(), DateTime.parse(windowTiming['start_at']!));
      expect(draft.endAt?.toUtc(), DateTime.parse(windowTiming['end_at']!));
      expect(await helper.privateBoundary(), before);
      expect(await helper.rows('beacon_room_message'), messages);
      for (final other in [f.author, reader]) {
        expect(await other.canSee(id), isFalse);
      }
      expect(
        await f.api.oauth.query(
          '''
SELECT user_id FROM public.beacon_participant WHERE beacon_id = @id AND user_id <> @owner
UNION ALL SELECT recipient_id FROM public.beacon_forward_edge WHERE beacon_id = @id
''',
          {'id': id, 'owner': helper.id},
        ),
        isEmpty,
      );
    },
  );

  test(
    'retry returns the same draft and source ids; changed title, parent or Facts cannot reuse the operation',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final other = await f.seed();
      final author = f.author;
      final first = await pinFact(parent, author.id, 'Use the side entrance');
      final second = await pinFact(
        parent,
        author.id,
        'Arrive before noon',
        room: true,
      );
      final args = {
        ...childInput(parent),
        'fact_ids': [first, second],
      };
      final result = await author.createDraft(args);
      expect(result['copied_fact_ids'], unorderedEquals([first, second]));
      final saved = await childEffects(f);
      final replay = await author.createDraft(args);
      expect(replay['request_id'], result['request_id']);
      expect(replay['copied_fact_ids'], result['copied_fact_ids']);
      expect(await childEffects(f), saved);
      final children = await f.api.oauth.query(
        'SELECT id FROM public.beacon WHERE parent_beacon_id = @parent',
        {'parent': parent},
      );
      expect(children.single.single, result['request_id']);
      final copies = await f.api.oauth.query(
        'SELECT origin_fact_card_id FROM public.beacon_fact_card WHERE beacon_id = @id',
        {'id': result['request_id']},
      );
      expect(copies.map((row) => row.single), unorderedEquals([first, second]));
      for (final change in [
        {'title': 'Deliver twice'},
        {'parent_request_id': other},
        {
          'fact_ids': [second],
        },
      ]) {
        expectMcpRefusal(
          await author.call(createChildTool, {...args, ...change}),
          'operation_id_reused',
        );
        expect(await childEffects(f), saved);
      }
    },
  );

  test(
    'a rerun after the operation record was lost finds the saved draft and its Fact copies',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final fact = await pinFact(parent, f.author.id, 'Ring the bell');
      final args = {
        ...childInput(parent),
        'fact_ids': [fact],
      };
      final result = await f.author.createDraft(args);
      final saved = await childEffects(f);
      // The state a crash leaves between saving the child and recording the
      // operation.
      await f.api.oauth.query('DELETE FROM public.agent_operation', {});
      expect(await f.author.createDraft(args), result);
      expect(result['copied_fact_ids'], [fact]);
      expect(await childEffects(f), saved);
    },
  );
});
