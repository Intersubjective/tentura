@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_refusal_fixture.dart';
import 'mcp_forward_reads_fixture.dart';

Future<void> main() => forwardTests('helper_path', (fixture) {
  test(
    'only people on the route see the ordered helper path instead of tree items',
    () async {
      final g = fixture();
      for (final viewer in [g.anna, g.boris, g.vera, g.lena]) {
        final response = await g.call(viewer, treeTool, {'helper_id': g.vera});
        expect(readToolOutput(response), {
          'items': <JsonObject>[],
          'nextCursor': null,
          'path': viewer == g.lena
              ? <JsonObject>[]
              : [g.node(g.anna), g.node(g.boris), g.node(g.vera)],
        });
        if (viewer == g.lena) {
          g.expectAbsent(response, [g.anna, g.boris, g.vera]);
        }
      }
    },
  );

  test(
    'two consecutive blocked intermediaries become one anonymous run',
    () async {
      final g = fixture();
      final relay = await g.person('Relay');
      final helper = await g.person('Helper');
      final hop = await g.edge(g.vera, relay, 7, parent: g.bv);
      await g.edge(relay, helper, 8, parent: hop);
      await g.offer(helper);
      await g.block(helper, g.boris);
      await g.block(helper, g.vera);
      final response = await g.call(helper, treeTool, {'helper_id': helper});
      expect(readToolOutput(response), {
        'items': <JsonObject>[],
        'nextCursor': null,
        'path': [
          g.node(g.anna),
          {'userId': null, 'displayName': null, 'anonymousCount': 2},
          g.node(relay),
          g.node(helper),
        ],
      });
      g.expectAbsent(response, [g.boris, g.vera]);
    },
  );

  test(
    'withdrawn, never offered and unknown helpers are indistinguishable',
    () async {
      final g = fixture();
      await g.api.oauth.query(
        '''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, status)
VALUES (@id, @helper, 1)
''',
        {'id': g.id, 'helper': g.kim},
      );
      JsonObject? refusal;
      for (final user in [g.kim, g.raf, generateId('U')]) {
        final response = await g.call(g.anna, treeTool, {'helper_id': user});
        expectMcpRefusal(response, 'request_unavailable');
        final result = requireResult(response);
        refusal ??= result;
        expect(result, refusal);
        expect(response.body, isNot(contains(user)));
        g.expectAbsent(response, [g.kim, g.raf]);
      }
    },
  );
});
