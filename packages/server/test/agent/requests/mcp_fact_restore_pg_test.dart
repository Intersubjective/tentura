@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_fact_write_fixture.dart';

Future<void> main() => lifecycleTests('fact_restoration', (fixture) {
  test(
    'restoring an earlier snapshot appends its text, files and provenance to history',
    () async {
      final room = await FactRoom.create(fixture().api);
      final fact = await room.pin('Gate A', files: true);
      final member = await FactSession.open(room);
      final original = appFiles(await member.card(fact));
      expect(original, contains(containsPair('mime', 'image/png')));
      await member.appCorrect(fact, 1, 'Gate B', clear: true);
      expect(appFiles(await member.card(fact)), isEmpty);
      final result = await member.apply(
        restoreFact,
        actionFields(restoreFact, fact),
      );
      expect(result['revisionSeq'], 3);
      final row = await member.card(fact);
      expect(row['revisionSeq'], 3);
      expect(row['factText'], 'Gate A');
      expect(appFiles(row), original);
      expectDetail(await member.get(fact), row);
      final history = await member.history(fact);
      expect(history.map((r) => r['seq']), [3, 2, 1]);
      expect(history.map((r) => r['factText']), [
        readText('Gate A'),
        readText('Gate B'),
        readText('Gate A'),
      ]);
      expect(history.first['restoredFromSeq'], 1);
    },
  );

  test(
    'a missing source revision or stale base cannot change history or chat',
    () async {
      final room = await FactRoom.create(fixture().api);
      final fact = await revisedCard(room);
      final member = await FactSession.open(room);
      final before = await member.effects();
      final fields = actionFields(restoreFact, fact);
      expectMcpRefusal(
        await member.attempt(restoreFact, {...fields, 'from_seq': 99}),
        'revision_not_found',
      );
      expect(await member.effects(), before);
      final stale = expectMcpRefusal(
        await member.attempt(restoreFact, {...fields, 'base_revision_seq': 1}),
        'conflict',
      );
      expect(stale['revisionSeq'], 2);
      expect(await member.effects(), before);
    },
  );
});
