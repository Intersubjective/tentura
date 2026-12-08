@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/util/agent_operation_digest.dart';

import 'mcp_confirmation_pg_fixture.dart';

Future<void> main() => ConfirmationPgFixture.register('hash', (fixture) {
  test('durable argument hashes depend only on business arguments', () async {
    final harness = fixture();
    final grant = await harness.issue();
    const firstId = 'first-contact-operation';
    const equalId = 'equivalent-contact-operation';
    const changedId = 'different-contact-operation';

    expect(
      expectConfirmationRequired(await harness.call(grant, id: firstId)),
      firstId,
    );
    expect(
      expectConfirmationRequired(
        await harness.call(
          grant,
          id: equalId,
          confirm: false,
          meta: {'test.example/trace': 'new'},
        ),
      ),
      equalId,
    );
    expect(
      expectConfirmationRequired(
        await harness.call(
          grant,
          id: changedId,
          target: 'Morgan',
        ),
      ),
      changedId,
    );

    final firstHash = await harness.expectPending(grant, firstId, 'confirm_id');
    expect(firstHash, agentOperationArgumentHash({'contact': contact}));
    expect(
      await harness.expectPending(grant, equalId, 'confirm_id'),
      firstHash,
    );
    expect(
      await harness.expectPending(grant, changedId, 'confirm_id'),
      isNot(firstHash),
    );
    expect(await harness.effects(), isEmpty);
  });

  test(
    'added request state leaves a matching confirmation ID retry valid',
    () async {
      final harness = fixture();
      final grant = await harness.issue();
      final id = expectConfirmationRequired(
        await harness.call(grant, revision: currentMcp),
      );
      final before = await harness.expectPending(grant, id, 'confirm_id');
      expectEffectResult(
        await harness.call(
          grant,
          revision: currentMcp,
          id: id,
          confirm: true,
          requestState: 'unrelated-client-request-state',
        ),
      );
      final completed = (await harness.operations(grant, negativeTool)).single;
      expect([completed[0], completed[1], completed[3]], [id, 'done', before]);
      expect(await harness.effects(), [
        [negativeTool, contact],
      ]);
    },
  );
});
