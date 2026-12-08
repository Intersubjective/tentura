@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'agent_budget_pg_fixture.dart';

const _day = '2026-01-15';

Future<void> main() => AgentBudgetPgFixture.register('reservation', (fixture) {
  test(
    'reserves every intended recipient before forwarding and refunds skips',
    () async {
      final harness = fixture();
      final grant = await harness.issue();
      Map<String, int>? beforeEffect;
      harness.beforeShare = () async {
        beforeEffect = await harness.usage(grant);
      };

      expectPerformed(await harness.share(grant, 30, skip: 5), 25);
      expect(await harness.effects(shareTool), 25);
      expect(beforeEffect, {_day: 30});
      expect(await harness.usage(grant), {_day: 25});
    },
  );

  test(
    'default policy allows 200 units and refuses the next recipient until UTC midnight',
    () async {
      final harness = fixture();
      final grant = await harness.issue(budget: null);
      expectPerformed(await harness.share(grant, 150), 150);
      expectPerformed(await harness.share(grant, 50, offset: 150), 50);

      expectRateLimited(
        await harness.share(grant, 1, offset: 200),
        equals(43200),
      );
      expect(await harness.usage(grant), {_day: 200});
      expect(await harness.effects(shareTool), 200);
    },
  );

  test('an unlimited grant records 1000 recipients in one UTC day', () async {
    final harness = fixture();
    final grant = await harness.issue(budget: 'unlimited');
    for (var batch = 0; batch < 5; batch++) {
      expectPerformed(
        await harness.share(grant, 200, offset: batch * 200),
        200,
      );
    }

    expect(await harness.effects(shareTool), 1000);
    expect(await harness.usage(grant), {_day: 1000});
  });

  test(
    'a batch that cannot fit leaves existing charges and effects unchanged',
    () async {
      final harness = fixture();
      final grant = await harness.issue();
      expectPerformed(await harness.share(grant, 190), 190);
      expect(await harness.effects(shareTool), 190);

      expectRateLimited(
        await harness.share(grant, 30, offset: 190),
        equals(43200),
      );
      expect(await harness.usage(grant), {_day: 190});
      expect(await harness.effects(shareTool), 190);
    },
  );

  test('an exhausted grant gets a fresh budget at UTC midnight', () async {
    final harness = fixture()..now = DateTime.utc(2026, 1, 15, 23, 59, 30);
    final grant = await harness.issue();
    expectPerformed(await harness.share(grant, 200), 200);

    expectRateLimited(await harness.share(grant, 1, offset: 200), equals(30));
    expect(await harness.effects(shareTool), 200);
    expect(await harness.usage(grant), {_day: 200});

    harness.now = DateTime.utc(2026, 1, 16, 0, 0, 1);
    expectPerformed(await harness.share(grant, 1, offset: 200), 1);
    expect(await harness.effects(shareTool), 201);
    expect(await harness.usage(grant), {_day: 200, '2026-01-16': 1});
  });

  test(
    'exhausting one grant leaves another grant for the same person available',
    () async {
      final harness = fixture();
      final first = await harness.issue();
      final second = await harness.issue();
      expect(second.id, isNot(first.id));
      expectPerformed(await harness.share(first, 200), 200);
      expectPerformed(await harness.share(second, 1, offset: 200), 1);

      expectRateLimited(
        await harness.share(first, 1, offset: 201),
        equals(43200),
      );
      expect(await harness.usage(first), {_day: 200});
      expect(await harness.usage(second), {_day: 1});
      expect(await harness.effects(shareTool), 201);
    },
  );
});
