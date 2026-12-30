@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_request_review_fixture.dart';

Future<void> main() => lifecycleTests('review_vote', (fixture) {
  test(
    'support rotates, done commits the draft, edits diverge and skip commits no choices',
    () async {
      final r = await Review.open(fixture());
      Future<void> check(List<String> draft, String label) async {
        final state = await r.state(r.a);
        expect(state, contains('mySupport'));
        expect(state['mySupport'] ?? const [], draft);
        expect(state['inCalcText'], label);
      }

      // Once the app shows an empty draft, the only choices left in storage
      // are committed. Check their targets without relying on version numbers.
      Future<List<Object?>> remainingChoices() async => [
        for (final row in await r.f.api.oauth.query(
          'SELECT target_id FROM public.beacon_closure_support WHERE beacon_id=@id AND voter_id=@voter',
          {'id': r.id, 'voter': r.a.id},
        ))
          row.single,
      ];

      expect(await r.act('support'), containsPair('released', isNull));
      await check([r.b.id], 'notCounted');
      for (final invalid in [r.a, await r.f.reader(r.id)]) {
        await r.invalid('support', {'user_id': invalid.id});
      }
      expect(
        await r.act('support', args: {'user_id': r.c.id}),
        containsPair('released', r.b.id),
      );
      await check([r.c.id], 'notCounted');
      await r.act('done');
      await check([r.c.id], 'counted');
      await r.act('support', args: {'user_id': r.c.id, 'on': false});
      await check([], 'differs');
      expect(await remainingChoices(), [r.c.id]);
      await r.act('skip');
      await check([], 'counted');
      expect(await remainingChoices(), isEmpty);
    },
  );
  test(
    'submitting twice records one vote and keeps its choices private from the author and peers',
    () async {
      final r = await Review.open(fixture());
      await r.act('support');
      final first = expectApplied(await r.send('done', key: 'commit-vote'));
      final after = await r.snapshot(r.a);
      expect(expectApplied(await r.send('done', key: 'commit-vote')), first);
      expect(await r.snapshot(r.a), after);
      final commits = await r.f.api.oauth.query(
        'SELECT voter_id FROM public.beacon_closure_commit WHERE beacon_id=@id',
        {'id': r.id},
      );
      expect(commits.map((row) => row.single), [r.a.id]);
      final submitted = await r.state(r.a);
      expect(submitted['inCalcText'], 'counted');
      expect(submitted['mySupport'], [r.b.id]);
      final author = await r.read(r.author);
      expect(author['role'], 'author');
      expectNoOtherBallots(author);
      for (final voter in r.helpers) {
        final review = await r.read(voter);
        expect(review['role'], 'voter');
        expect(review, contains('mySupport'));
        expect(review['mySupport'] ?? const [], [if (voter == r.a) r.b.id]);
        expectNoOtherBallots(review);
      }
    },
  );
}, lastInclusiveVersion: '0436');
