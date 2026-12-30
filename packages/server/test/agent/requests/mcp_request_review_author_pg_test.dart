@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_request_review_fixture.dart';

Future<void> main() => lifecycleTests('review_author', (fixture) {
  test(
    'outcomes replace one helper’s judgement, reject outsiders and clear explicitly',
    () async {
      final r = await Review.open(fixture());
      final outsider = await r.f.reader(r.id);
      for (final choice in ['done', 'notDone', 'cantJudge', 'clear']) {
        await r.act('outcome', args: {'outcome': choice});
        final state = await r.state(r.author);
        expect(state, contains('outcomes'));
        expect(state['outcomes'] ?? const [], [
          if (choice != 'clear') {'helperId': r.a.id, 'outcome': choice},
        ]);
        await r.invalid('outcome', {'user_id': outsider.id, 'outcome': choice});
      }
    },
  );
  test(
    'the app shows a trimmed story, retains it on overflow and removes it on empty input',
    () async {
      final r = await Review.open(fixture());
      await r.act('story', args: {'body': '  $story  '});
      expect((await r.state(r.author))['story'], story);
      await r.invalid('story', {'body': 'x' * 2001});
      expect((await r.state(r.author))['story'], story);
      await r.act('story', args: {'body': ''});
      expect((await r.state(r.author))['story'], isNull);
    },
  );
  test(
    'a complete split survives invalid edits, renormalizes on notDone and can be removed',
    () async {
      final r = await Review.open(fixture());
      Future<void> check(List<JsonObject> shares) async {
        final state = await r.state(r.author);
        expect(state, contains('split'));
        expect(
          state['split'] ?? const [],
          unorderedEquals([
            for (final s in shares) {'helperId': s['user_id'], 'pct': s['pct']},
          ]),
        );
      }

      await r.act('split');
      await check(r.shares());
      for (final bad in [
        r.shares(55),
        r.shares(59, 21),
        r.shares(50, 50, null),
      ]) {
        await r.invalid('split', {'split': bad});
        await check(r.shares());
      }
      await r.act('outcome', args: {'user_id': r.c.id, 'outcome': 'notDone'});
      await check(r.shares(75, 25, null));
      await r.act('split', args: {'split': []});
      await check([]);
    },
  );
}, lastInclusiveVersion: '0436');
