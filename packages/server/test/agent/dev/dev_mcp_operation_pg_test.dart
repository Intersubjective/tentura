@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';

Future<void> main() => ConfirmationPgFixture.register('dev_operation', (
  fixture,
) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start(registry: 'confirmation');
  });

  test(
    'replay hashes only business arguments and runs once per puppet',
    () async {
      final harness = fixture();
      final puppets = DevPuppetPgFixture(harness.oauth.writer);
      final first = await addMcpPuppet(puppets, 'first');
      final second = await addMcpPuppet(puppets, 'second');
      expect(await _operations(harness), isEmpty);
      const id = 'shared-operation';
      const text = 'Join us for lunch tomorrow.';
      final oauth = await harness.issue(mode: AgentConfirmMode.none);
      // Establish the digest by sending the same business arguments through
      // public MCP, where there is no act_as in the request.
      expectEffectResult(
        await harness.call(
          oauth,
          via: router.production,
          tool: outwardTool,
          id: id,
          target: text,
        ),
      );
      final publicRow = (await _operations(harness)).single;
      expect(publicRow, [oauth.id, id, 'done', isNotEmpty, false]);
      final businessHash = publicRow[3];

      final initial = await router.call(outwardTool, {
        'act_as': first.user,
        'contact': text,
        'operation_id': id,
      });
      expectEffectResult(initial);
      final firstRow = [first.grant, id, 'done', businessHash, false];
      expect(
        await _operations(harness),
        unorderedEquals([publicRow, firstRow]),
      );

      final replay = await router.call(outwardTool, {
        'operation_id': id,
        'contact': text,
        'act_as': first.user,
      });
      expectEffectResult(replay);
      expect(confirmationResult(replay), confirmationResult(initial));
      expect(
        await _operations(harness),
        unorderedEquals([publicRow, firstRow]),
      );
      final effectsAfterFirstPuppet = [
        [outwardTool, text],
        [outwardTool, text],
      ];
      expect(await harness.effects(), effectsAfterFirstPuppet);

      final changed = confirmationResult(
        await router.call(outwardTool, {
          'act_as': first.user,
          'contact': 'Join us for lunch next week.',
          'operation_id': id,
        }),
      );
      expect(changed['isError'], isTrue);
      expect(
        toolErrorDetails(changed),
        containsPair('code', 'operation_id_reused'),
      );
      expect(await harness.effects(), effectsAfterFirstPuppet);

      expectEffectResult(
        await router.call(outwardTool, {
          'act_as': second.user,
          'contact': text,
          'operation_id': id,
        }),
      );
      expect(
        await _operations(harness),
        unorderedEquals([
          publicRow,
          firstRow,
          [second.grant, id, 'done', businessHash, false],
        ]),
      );
      expect(await harness.effects(), [
        ...effectsAfterFirstPuppet,
        [outwardTool, text],
      ]);
    },
  );

  test(
    'an outward call without act_as writes neither an operation nor an effect',
    () async {
      final harness = fixture();
      final puppet = await addMcpPuppet(
        DevPuppetPgFixture(harness.oauth.writer),
        'missing-actor',
      );
      const arguments = {
        'contact': 'See you at lunch.',
        'operation_id': 'missing-actor',
      };
      expectMcpError(await router.call(outwardTool, arguments), -32602);
      expect(await _operations(harness), isEmpty);
      expect(await harness.effects(), isEmpty);

      expectEffectResult(
        await router.call(outwardTool, {...arguments, 'act_as': puppet.user}),
      );
      expect((await _operations(harness)).single.last, isFalse);
      expect(await harness.effects(), [
        [outwardTool, arguments['contact']],
      ]);
    },
  );
});

// The operation stores a canonical digest, not a raw arguments column.
// Inspect the whole persisted record for act_as so this also detects a leak
// into any JSON field on the operation, without requiring raw args storage.
Future<Result> _operations(ConfirmationPgFixture harness) =>
    harness.oauth.query(
      r'''
SELECT grant_id::text, operation_id, state, args_hash::text,
       jsonb_path_exists(to_jsonb(operation), '$.**.act_as') AS stores_act_as
FROM public.agent_operation AS operation WHERE tool = @tool
''',
      {'tool': outwardTool},
    );
