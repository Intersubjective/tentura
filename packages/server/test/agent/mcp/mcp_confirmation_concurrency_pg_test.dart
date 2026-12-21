@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';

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

      // Hold the winner in flight until the other confirmation returns.
      // After completion a matching retry legitimately replays the result.
      final release = Completer<void>();
      final calls = [
        for (final rpcId in ['retry-one', 'retry-two'])
          harness.call(
            grant,
            id: id,
            confirm: true,
            via: harness.newProbe(harness.oauth, beforeEffect: release.future),
            rpcId: rpcId,
          ),
      ];
      await Future.any(calls).whenComplete(release.complete);
      final responses = await Future.wait(calls);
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
