@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../mcp/mcp_confirmation_pg_fixture.dart'
    show expectConfirmationRequired;
import '../mcp/mcp_coverage_fixture.dart'
    show actionDescriptors, names, readInventory;
import '../mcp/mcp_pg_fixture.dart';
import 'mcp_forward_controls_fixture.dart';

Future<void> main() => registerGrantTests('forward_permissions', (fixture) {
  for (final tool in [...controlReads, ...controls.keys]) {
    final read = controlReads.contains(tool);
    test(
      '$tool requires its scope and a live grant, without side effects on denial',
      () async {
        final api = fixture();
        final actor = await controlGrant(api, scopes: authorizeScopes);
        final descriptor = await discover(actor, tool);
        final scope =
            (descriptor['scopes']! as List<Object?>).single! as String;
        if (tool == setMute) {
          final actions = actionDescriptors(readInventory());
          expect(actions.keys, contains(tool));
          final recorded = names(actions[tool]!, 'scopes').single;
          expect(
            recorded,
            isIn(authorizeScopes.where((s) => s.endsWith('.write'))),
          );
          expect(
            scope,
            recorded,
            reason: 'Challenge the documented routing write scope',
          );
        } else {
          expect(scope, read ? readScope : 'requests.write');
        }
        expect(descriptor['annotations'], containsPair('readOnlyHint', read));
        final args = await controlTarget(actor, tool);
        await api.expectMutationSuccess(
          await api.humanJwt(),
          revokeGrant(actor.grant.id),
          'agentGrantRevoke',
        );
        final before = await controlState(api);
        expectMcpUnauthenticated(await invokeControl(actor, tool, args));
        expect(await controlState(api), before);
        final limited = await controlGrant(
          api,
          scopes: read ? requestScopes : [readScope],
        );
        final restricted = await controlState(api);
        expectMcpScopeDenial(await invokeControl(limited, tool, args), scope);
        expect(await controlState(api), restricted);
      },
    );
    if (read) continue;

    test(
      '$tool respects confirmation policy and records one completed operation for its grant',
      () async {
        final api = fixture();
        final actor = await controlGrant(
          api,
          scopes: authorizeScopes,
          mode: AgentConfirmMode.allOutward,
        );
        final descriptor = await discover(actor, tool);
        final kind = descriptor['kind'];
        expect(kind, isIn(['outward', 'destructive', 'private']));
        if (tool == confirmOffer || tool == updateShare) {
          expect(kind, 'outward');
        }
        final args = await controlTarget(actor, tool);
        final before = await controlState(api);
        const id = 'approved-operation';
        final first = await actor.call(tool, id, args);
        if (kind == 'private') {
          expectApplied(first);
        } else {
          expect(expectConfirmationRequired(first), id);
          expect(await controlState(api), before);
          expectApplied(await actor.call(tool, id, args, confirm: true));
        }
        expect(await controlState(api), isNot(before));
        final logged = await actor.privacy.operations(actor.grant, tool);
        expect(logged.single[0], id);
        expect(logged.single[1], 'done');
      },
    );
  }
});
