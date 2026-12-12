@Tags(['pg', 'multi-connection'])
library;

import 'package:test/test.dart';

import 'mcp_confirmation_pg_fixture.dart';

Future<void> main() => ConfirmationPgFixture.register('race', (fixture) {
  test(
    'two simultaneous confirmations consume one operation and apply one effect',
    () async {
      final harness = fixture();
      final grant = await harness.issue();
      final id = expectConfirmationRequired(await harness.call(grant));
      await harness.expectPending(grant, id, 'confirm_id');
      expect(await harness.effects(), isEmpty);

      final secondClient = harness.newProbe(harness.oauth);
      final responses = await Future.wait([
        harness.call(grant, id: id, confirm: true, rpcId: 'retry-one'),
        harness.call(
          grant,
          id: id,
          confirm: true,
          via: secondClient,
          rpcId: 'retry-two',
        ),
      ]);
      final results = [
        confirmationResult(responses[0], rpcId: 'retry-one'),
        confirmationResult(responses[1], rpcId: 'retry-two'),
      ];
      expect(
        results,
        unorderedEquals([
          allOf(
            containsPair('structuredContent', performed),
            isNot(containsPair('isError', true)),
          ),
          containsPair('isError', true),
        ]),
      );
      expect(await harness.effects(), [
        [negativeTool, contact],
      ]);
      final row = (await harness.operations(grant, negativeTool)).single;
      expect([row[0], row[1], row[2]], [id, 'done', 'confirm_id']);
    },
  );
}, connections: 4);
