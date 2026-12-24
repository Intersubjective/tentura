@Tags(['pg', 'multi-connection'])
library;

import 'package:test/test.dart';

import 'agent_budget_pg_fixture.dart';

Future<void> main() => AgentBudgetPgFixture.register('burst', (fixture) {
  test(
    '120 calls per minute include reads and the retry delay restores access only where exhausted',
    () async {
      final harness = fixture();
      final first = await harness.issue();
      final second = await harness.issue();
      expectProfile(await harness.call(second, readTool));
      for (var call = 0; call < 119; call++) {
        expectProfile(await harness.call(first, readTool));
      }
      expectPerformed(await harness.call(first, privateTool), 1);
      expectProfile(await harness.call(second, readTool));

      final retry = expectRateLimited(
        await harness.call(first, readTool),
        inInclusiveRange(1, 60),
      );
      expectProfile(await harness.call(second, readTool));

      harness.now = harness.now.add(Duration(seconds: retry + 1));
      expectProfile(await harness.call(first, readTool));
      expectProfile(await harness.call(second, readTool));
    },
  );

  test(
    'a call stamped in an earlier utc_minute than the counter is rate-limited',
    () async {
      final harness = fixture();
      final grant = await harness.issue();
      harness.now = DateTime.utc(2026, 1, 15, 12, 1);
      expectProfile(await harness.call(grant, readTool));
      harness.now = DateTime.utc(2026, 1, 15, 12, 0, 30);
      expectRateLimited(
        await harness.call(grant, readTool),
        inInclusiveRange(1, 60),
      );
    },
  );

  test(
    'two running servers with separate connection pools share a grant call count',
    () async {
      final harness = fixture();
      final grant = await harness.issue();
      for (var call = 0; call < 60; call++) {
        expectProfile(await harness.call(grant, readTool));
      }
      final second = await harness.readsOnIndependentServer(grant, 61);
      second.take(60).forEach(expectProfile);
      expectRateLimited(second.last, inInclusiveRange(1, 60));
      expectRateLimited(
        await harness.call(grant, readTool),
        inInclusiveRange(1, 60),
      );
    },
  );
}, connections: 4);
