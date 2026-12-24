@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_fact_copy_save_fixture.dart';

Future<void> main() => lifecycleTests('fact_copy_history', (fixture) {
  test(
    'a third revision becomes an independent first revision without exposing private editors or origin',
    () async {
      final source = await FactRoom.create(fixture().api);
      final editor = await source.invite();
      final copier = await source.invite();
      final room = await FactRoom.create(source.api, owner: copier);
      final caller = await FactSession.open(room, asUser: copier);
      final member = await factReader(room.api, await room.invite());
      final fact = await source.pin(
        'Confidential first draft',
        files: true,
        visibility: 1,
      );
      await source.edit(fact, 'Private second draft', by: editor);
      await source.edit(fact, 'Approved route', base: 2);
      final copy = await caller.createCopy(fact);
      final snapshot = await caller.card(copy);
      expect(snapshot['revisionSeq'], 1);
      expect(snapshot['factText'], 'Approved route');
      expect(appFiles(snapshot), hasLength(2));
      final args = target(room.id, copy);
      final secrets = [
        source.id,
        fact,
        source.author,
        editor,
        'Confidential first draft',
        'Private second draft',
      ];
      final origin = await member.call(factOrigin, args);
      expect(readToolOutput(origin), {'available': false});
      absent(origin.body, secrets);
      final swapped = await member.call(factRevisions, target(room.id, fact));
      refused(swapped);
      absent(swapped.body, secrets);
      final history = await member.call(factRevisions, args);
      absent(history.body, secrets);
      final page = readToolOutput(history);
      expect(page, containsPair('nextCursor', null));
      final revision = jsonRows(
        page['items'],
      ).where((r) => r['entry'] == 'revision').single;
      expect(revision['seq'], 1);
      expect(revision['actorId'], copier);
      expect(revision['factText'], readText('Approved route'));
      await source.edit(
        fact,
        'Sources changed',
        by: editor,
        base: 3,
        clear: true,
      );
      expect(await caller.card(copy), snapshot);
      expect(await member.read(factRevisions, args), page);
      await source.remove(fact);
      expect(await caller.card(copy), snapshot);
      expect(await member.read(factRevisions, args), page);
    },
  );

  test(
    'an app correction to the copy does not edit the source or its history',
    () async {
      final source = await FactRoom.create(fixture().api);
      final room = await FactRoom.create(
        source.api,
        owner: await source.invite(),
      );
      final caller = await FactSession.open(room, asUser: room.author);
      final original = FactSession(source, caller.who);
      final fact = await source.pin('Shared route', files: true);
      final card = await original.card(fact);
      final history = await original.history(fact);
      final copy = await caller.createCopy(fact);
      await caller.appCorrect(copy, 1, 'Local route', clear: true);
      expect((await caller.get(copy))['factText'], readText('Local route'));
      expect((await caller.history(copy)).map((r) => r['seq']), [2, 1]);
      expect(await original.card(fact), card);
      expect(await original.history(fact), history);
    },
  );
});
