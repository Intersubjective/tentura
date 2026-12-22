@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'mcp_fact_write_fixture.dart';

Future<void> main() => lifecycleTests('fact_read_only', (fixture) {
  for (final place in ['closed Post', 'expired Post', 'closed Request']) {
    test(
      'a $place retains readable history and chat but accepts no maintenance or quotes',
      () async {
        final room = await FactRoom.create(
          fixture().api,
          post: place.endsWith('Post'),
        );
        final fact = await revisedCard(room);
        final author = await FactSession.open(room, asUser: room.author);
        final message = await author.message('Existing chat');
        final row = await author.card(fact);
        final history = await author.history(fact);
        expect(history.map((r) => r['seq']), [2, 1]);
        if (place == 'expired Post') {
          await room.api.oauth.query(
            "UPDATE public.beacon SET expires_at=now()-interval '1 hour' WHERE id=@id",
            {'id': room.id},
          );
        } else {
          await room.api.oauth.query(
            'UPDATE public.beacon SET status=@closed WHERE id=@id',
            {
              'id': room.id,
              'closed': BeaconStatus.closed.smallintValue,
            },
          );
        }
        final before = await author.effects();
        for (final tool in factWrites.values) {
          expectMcpRefusal(
            await author.submit(tool, actionFields(tool, fact)),
            'fact_not_editable',
          );
          expect(await author.effects(), before, reason: tool);
        }
        await _expectQuoteRefusal(author, fact);
        expect(await author.effects(), before);
        expect(await author.card(fact), row);
        expectDetail(await author.get(fact), row);
        expect(await author.history(fact), history);
        expect((await author.appMessage(message))['body'], 'Existing chat');
      },
    );
  }

  for (final post in [false, true]) {
    test(
      'an unpublished ${post ? 'Post' : 'Request'} permits only silent removal of a copied Fact',
      () async {
        final source = await FactRoom.create(fixture().api);
        final original = await source.pin('Original directions');
        final draft = await FactRoom.create(
          source.api,
          owner: source.author,
          draft: true,
          post: post,
        );
        final fact = await draft.copyIn(original);
        final author = await FactSession.open(draft, asUser: draft.author);
        expect((await author.card(fact))['revisionSeq'], 1);
        final before = await author.effects();
        for (final tool in factWrites.values) {
          if (tool == removeFact) continue;
          expectMcpRefusal(
            await author.attempt(tool, actionFields(tool, fact, base: 1)),
            'fact_not_editable',
          );
          expect(await author.effects(), before, reason: tool);
        }
        await _expectQuoteRefusal(author, fact);
        expect(await author.effects(), before, reason: discussionPost);
        await author.apply(removeFact, actionFields(removeFact, fact));
        expect(await draft.appList(author.who), isEmpty);
        final after = await author.effects();
        for (final table in ['beacon_room_message', 'beacon_activity_event']) {
          expect(after[table], before[table]);
        }
        expect(
          await draft.api.oauth.query(
            'SELECT id FROM public.beacon_fact_card WHERE id=@id',
            {'id': fact},
          ),
          isEmpty,
        );
        expect((await source.appList(author.who)).single['id'], original);
      },
    );
  }
});

// A valid quote must reach a documented refusal, not fail schema validation.
// Discussion posts can be refused by the room policy before the Fact check.
Future<void> _expectQuoteRefusal(FactSession author, String fact) async {
  final response = await author.attempt(discussionPost, {
    ...quoteFields(fact),
    'body': 'Check route',
  });
  refused(response);
  expect(response.body, isNot(contains('confirmation_required')));
}
