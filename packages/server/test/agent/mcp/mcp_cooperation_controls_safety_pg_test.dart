@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_cooperation_fixture.dart';
import 'mcp_cooperation_writes_fixture.dart';
import 'mcp_pg_fixture.dart';

Future<void> main() => controlTests('control_safety', (fixture) {
  for (final entry in {
    ...writeScopes,
    profile: 'profile.write',
    blockPerson: 'trust.write',
  }.entries) {
    final tool = entry.key;
    final scope = entry.value;
    final outward = {availability, profile, blockPerson}.contains(tool);
    test(
      '$tool enforces $scope, revocation, confirmation policy, budget and durable replay',
      () async {
        final c = fixture();
        final edit = await editFor(c, tool);
        final reader = await c.asUser(c.owner, 'tentura.read');
        final revoked = await c.asUser(c.owner, scope);
        await c.data.mcp.oauth.query(
          'UPDATE public.agent_grant SET revoked_at=clock_timestamp() WHERE id=@grant::uuid',
          {'grant': revoked.grant},
        );
        final actor = await c.asUser(c.owner, scope);
        final grant = (id: actor.grant, token: actor.token);
        await c.data.mcp.oauth.query(
          '''
UPDATE public.agent_grant SET policy=jsonb_set(policy,'{daily_outward_budget}','1'::jsonb)
WHERE id=@grant::uuid
''',
          {'grant': actor.grant},
        );
        const op = 'personal-edit';
        final input = {...edit.args, 'operation_id': op};
        final before = await controlState(c);
        expectMcpScopeDenial(await reader.call(tool, input), scope);
        expect(await controlState(c), before);
        expectMcpUnauthenticated(await revoked.call(tool, input));
        expect(await controlState(c), before);
        final response = await actor.call(tool, input);
        if (outward) {
          expect(expectConfirmationRequired(response), op);
          expect(await controlState(c), before);
          expect(await actor.usage(), 0);
        }
        final confirmed = {...input, if (outward) 'confirm': true};
        final result = expectApplied(
          outward ? await actor.call(tool, confirmed) : response,
        );
        final applied = await controlState(c);
        expect(applied, isNot(equals(before)));
        expect(applied['votes'], before['votes']);
        if (tool == profile) {
          expect(
            await reader.read(settings),
            containsPair('discoverability', false),
          );
        }
        expect(await actor.usage(), outward ? 1 : 0);
        if (outward) {
          final args = {...edit.different, 'operation_id': 'next-edit'};
          final attempt = await actor.call(tool, args);
          final refusal = attempt.body.contains('confirmation_required')
              ? await actor.call(tool, {...args, 'confirm': true})
              : attempt;
          expectMcpRefusal(refusal, 'rate_limited');
          expect(await controlState(c), applied);
        }
        await edit.later();
        final later = await controlState(c);
        expect(later, isNot(equals(applied)));
        expect(expectApplied(await actor.call(tool, confirmed)), result);
        expect(await controlState(c), later);
        expectMcpRefusal(
          await actor.call(tool, {...confirmed, ...edit.different}),
          'operation_id_reused',
        );
        expect(await controlState(c), later);
        expect(await actor.usage(), outward ? 1 : 0);
        final operations = await c.data.privacy.operations(grant, tool);
        expect(operations.where((r) => r[1] == 'done').map((r) => r[0]), [op]);
      },
    );
  }
});
