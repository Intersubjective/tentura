@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_fact_write_fixture.dart';

Future<void> main() => lifecycleTests('fact_removal', (fixture) {
  test(
    'removal unlinks the message and retires the Fact everywhere; only a fresh pin recovers it',
    () async {
      final room = await FactRoom.create(fixture().api);
      final member = await FactSession.open(room);
      final message = await member.message('Orchard directions');
      final fields = pinFields('Orchard directions', source: message);
      final id = (await member.apply(pinFact, fields))['fact_id']! as String;
      await member.appCorrect(id, 1, 'Orchard route');
      expect((await member.appMessage(message))['linkedFactCardId'], id);
      Future<void> lists({required bool present}) async {
        final expected = [if (present) id];
        expect((await room.appList(member.who)).map((r) => r['id']), expected);
        for (final tool in [factsList, factSearch]) {
          final result = await member.who.read(
            tool,
            factArgs(tool, room.id, id),
          );
          expect(
            jsonRows(
              result['items'],
            ).map((r) => r[tool == factSearch ? 'factCardId' : 'id']),
            expected,
            reason: tool,
          );
        }
      }

      await lists(present: true);
      expect((await member.get(id))['revisionSeq'], 2);
      await member.apply(removeFact, actionFields(removeFact, id));
      await lists(present: false);
      final gone = await member.who.call(factGet, target(room.id, id));
      refused(gone);
      absent(gone.body, ['Orchard route', 'Orchard directions']);
      expect(
        await member.appMessage(message),
        containsPair('linkedFactCardId', null),
      );
      final removed = await member.effects();
      for (final tool in [correctFact, restoreFact]) {
        expectMcpRefusal(
          await member.attempt(tool, actionFields(tool, id)),
          'fact_removed',
        );
        expect(await member.effects(), removed);
      }
      for (final (visibility, code) in [
        (0, 'request_unavailable'),
        (1, 'fact_removed'),
      ]) {
        expectMcpRefusal(
          await member.attempt(setVisibility, {
            'fact_id': id,
            'visibility': visibility,
          }),
          code,
        );
        expect(await member.effects(), removed);
      }
      final replacement =
          (await member.apply(pinFact, fields))['fact_id']! as String;
      expect(replacement, isNot(id));
      expect(
        (await member.appMessage(message))['linkedFactCardId'],
        replacement,
      );
      expect((await member.card(replacement))['revisionSeq'], 1);
    },
  );
});
