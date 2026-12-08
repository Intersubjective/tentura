@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';

import 'mcp_confirmation_pg_fixture.dart';

Future<void> main() => ConfirmationPgFixture.register('modes', (fixture) {
  test(
    'none runs a negative tool immediately while negative-only gates it',
    () async {
      final harness = fixture();
      final grant = await harness.issue(mode: AgentConfirmMode.none);
      expectEffectResult(await harness.call(grant, id: 'without-confirmation'));
      expect(await harness.effects(), [
        [negativeTool, contact],
      ]);
      expect(
        (await harness.operations(grant, negativeTool)).map((row) => row[1]),
        isNot(contains('awaiting_confirmation')),
      );

      await harness.setMode(grant, AgentConfirmMode.negativeOnly);
      final id = expectConfirmationRequired(await harness.call(grant));
      expect(await harness.effects(), [
        [negativeTool, contact],
      ]);
      await harness.expectPending(grant, id, 'confirm_id');
    },
  );

  test(
    'negative-only runs a non-negative outward tool and defers the negative tool',
    () async {
      final harness = fixture();
      final grant = await harness.issue();
      expectEffectResult(await harness.call(grant, tool: outwardTool));
      expect(await harness.effects(), [
        [outwardTool, contact],
      ]);
      expect(
        (await harness.operations(grant, outwardTool)).map((row) => row[1]),
        isNot(contains('awaiting_confirmation')),
      );

      final id = expectConfirmationRequired(
        await harness.call(grant, id: null),
      );
      expect(await harness.effects(), [
        [outwardTool, contact],
      ]);
      await harness.expectPending(grant, id, 'confirm_id');
    },
  );

  test(
    'all-outward defers an invitation until its matching confirmation',
    () async {
      final harness = fixture();
      final grant = await harness.issue(mode: AgentConfirmMode.allOutward);
      final id = expectConfirmationRequired(
        await harness.call(grant, tool: outwardTool),
      );
      expect(await harness.effects(), isEmpty);
      await harness.expectPending(grant, id, 'confirm_id', tool: outwardTool);

      expectEffectResult(
        await harness.call(grant, tool: outwardTool, id: id, confirm: true),
      );
      expect(await harness.effects(), [
        [outwardTool, contact],
      ]);
      final row = (await harness.operations(grant, outwardTool)).single;
      expect(row[0], id);
      expect(row[1], 'done');
    },
  );

  test(
    'a retry of a pending invitation uses the current outward confirmation policy',
    () async {
      final harness = fixture();
      final grant = await harness.issue();
      const pendingId = 'pending-invitation';
      final interruption = Exception('Invitation sending was interrupted');
      harness.beforeOutwardEffect = () => throw interruption;
      try {
        await harness.call(grant, tool: outwardTool, id: pendingId);
      } on Exception catch (error) {
        if (!identical(error, interruption)) rethrow;
      } finally {
        harness.beforeOutwardEffect = null;
      }
      expect(harness.toolInvocations, 1);
      expect(await harness.effects(), isEmpty);
      final pending = await harness.operations(grant, outwardTool);

      // An interrupted worker cannot renew its lease. Age the lease, if the
      // handler left one, so the retry is eligible to resume the operation.
      await harness.oauth.query(
        '''
UPDATE public.agent_operation
SET lease_until = clock_timestamp() - interval '1 day'
WHERE grant_id = @grant::uuid AND tool = @tool AND operation_id = @id
  AND state = 'running'
''',
        {'grant': grant.id, 'tool': outwardTool, 'id': pendingId},
      );
      await harness.setMode(grant, AgentConfirmMode.allOutward);
      const retryId = 'resume-invitation';
      final retry = await harness.call(
        grant,
        tool: outwardTool,
        id: pendingId,
        rpcId: retryId,
      );
      expect(expectConfirmationRequired(retry, rpcId: retryId), pendingId);
      expect(
        pending,
        hasLength(1),
        reason: 'The first MCP call starts the operation',
      );
      expect(pending.single[0], pendingId);
      expect(pending.single[1], isIn(['running', 'partial', 'failed']));
      final resumed = (await harness.operations(grant, outwardTool)).single;
      expect(
        [resumed[0], resumed[1], resumed[2]],
        [
          pendingId,
          'awaiting_confirmation',
          'confirm_id',
        ],
      );
      expect(resumed[3], pending.single[3]);
      expect(harness.toolInvocations, 1);
      expect(await harness.effects(), isEmpty);
    },
  );
});
