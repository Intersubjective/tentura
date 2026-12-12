@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'agent_budget_pg_fixture.dart';

Future<void> main() => AgentBudgetPgFixture.register('units', (fixture) {
  test(
    'removing a person costs one unit and private writes and reads are free',
    () async {
      final harness = fixture();
      final grant = await harness.issue();

      expectPerformed(await harness.call(grant, privateTool), 1);
      expectProfile(await harness.call(grant, readTool));
      expect((await harness.usage(grant)).values, everyElement(0));
      expect(await harness.effects(privateTool), 1);

      expectPerformed(
        await harness.call(
          grant,
          removeTool,
          arguments: {'person_id': 'person-1'},
        ),
        1,
      );
      expect(await harness.effects(removeTool), 1);
      expect(await harness.usage(grant), {'2026-01-15': 1});

      expectPerformed(await harness.call(grant, privateTool), 1);
      expectProfile(await harness.call(grant, readTool));
      expect(await harness.effects(privateTool), 2);
      expect(await harness.usage(grant), {'2026-01-15': 1});
    },
  );
});
