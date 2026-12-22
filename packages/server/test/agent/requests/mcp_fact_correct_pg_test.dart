@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_fact_write_fixture.dart';

Future<void> main() => lifecycleTests('fact_corrections', (fixture) {
  test(
    'another member corrects text without losing source attachments or the original revision',
    () async {
      final room = await FactRoom.create(fixture().api);
      final member = await FactSession.open(room);
      final fact = await room.pin('Original directions', files: true);
      final files = appFiles(await member.card(fact));
      expect(files, hasLength(2));
      final result = await member.apply(
        correctFact,
        actionFields(correctFact, fact, base: 1),
      );
      expect(result['revisionSeq'], 2);
      final row = await member.card(fact);
      expect(row['revisionSeq'], 2);
      expect(row['factText'], 'New directions');
      expect(appFiles(row), files);
      expectDetail(await member.get(fact), row);
      final history = await member.history(fact);
      expect(history.map((r) => r['seq']), [2, 1]);
      expect(history.last['factText'], readText('Original directions'));
    },
  );

  test(
    'an app edit wins over a stale correction until the member rereads and reapplies',
    () async {
      final room = await FactRoom.create(fixture().api);
      final member = await FactSession.open(room);
      final fact = await room.pin('Original directions');
      final stale = actionFields(correctFact, fact, base: 1);
      expect((await member.get(fact))['revisionSeq'], 1);
      await member.appCorrect(fact, 1, 'App directions');
      final before = await member.effects();
      final refusal = expectMcpRefusal(
        await member.attempt(correctFact, stale),
        'conflict',
      );
      expect(refusal['revisionSeq'], 2);
      expect(await member.effects(), before);
      final head = await member.get(fact);
      expect(head['factText'], readText('App directions'));
      expect(head['revisionSeq'], 2);
      final applied = await member.apply(correctFact, {
        ...stale,
        'base_revision_seq': head['revisionSeq'],
      });
      expect(applied['revisionSeq'], 3);
      expect((await member.card(fact))['factText'], 'New directions');
      expect((await member.history(fact)).map((r) => r['seq']), [3, 2, 1]);
    },
  );
});
