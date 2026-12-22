@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart' show callPeopleReadTool;
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'mcp_forward_reads_fixture.dart';

Future<void> main() => forwardTests('forward_denials', (fixture) {
  test(
    'neither read distinguishes unknown, malformed, Post or unreadable Request ids',
    () async {
      final g = fixture();
      final other = await g.person('Private organizer');
      final hidden = await g.people.createRequest(other, 'Private project');
      final post = generateId('B');
      final root = generateId('M');
      await g.api.oauth.query(
        '''
INSERT INTO public.beacon (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES (@id, @author, '', '', 1, 0, false, now())
''',
        {'id': post, 'author': g.anna},
      );
      await g.api.oauth.query(
        '''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES (@root, @id, @author, 'Orchard chat')
''',
        {'root': root, 'id': post, 'author': g.anna},
      );
      await g.api.oauth.query(
        'UPDATE public.beacon SET post_root_message_id = @root WHERE id = @id',
        {'root': root, 'id': post},
      );
      JsonObject? refusal;
      for (final tool in forwardReads) {
        for (final id in [generateId('B'), 'not-a-request', post, hidden]) {
          final response = await g.call(g.anna, tool, {'request_id': id});
          expectMcpRefusal(response, 'request_unavailable');
          final result = requireResult(response);
          refusal ??= result;
          expect(result, refusal);
          g.expectAbsent(response, [g.anna, other]);
          for (final value in [
            id,
            'Private project',
            'Orchard chat',
            '"count"',
            '"items"',
            '"total"',
          ]) {
            expect(response.body, isNot(contains(value)));
          }
        }
      }
    },
  );

  test(
    'read-only discovery requires just tentura.read; missing, revoked and write-only credentials get challenges',
    () async {
      final g = fixture();
      final api = g.api;
      final tokens = await api.issueGrant(scopes: [readScope]);
      final listed = listedMcpTools(
        await listMcpTools(api.probe, tokens.access),
      );
      final tools = {for (final entry in listed) entry['name']: entry};
      expect(tools.keys, containsAll(forwardReads));
      final args = {'request_id': g.id};
      for (final tool in forwardReads) {
        expect(tools[tool]!['annotations'], containsPair('readOnlyHint', true));
        expect(tools[tool]!['securitySchemes'], [
          containsPair('scopes', [readScope]),
        ]);
        readToolOutput(
          await callPeopleReadTool(api, tokens.access, tool, args),
        );
        expectMcpUnauthenticated(
          await api.probe.post(
            'tools/call',
            revision: '2025-11-25',
            params: {'name': tool, 'arguments': args},
          ),
        );
      }
      await api.expectMutationSuccess(
        await api.humanJwt(),
        revokeGrant(await api.grantId(tokens)),
        'agentGrantRevoke',
      );
      await api.oauth.query('DELETE FROM public.oauth_authorize_tx');
      final write = await api.issueGrant(scopes: ['requests.write']);
      for (final tool in forwardReads) {
        expectMcpUnauthenticated(
          await callPeopleReadTool(api, tokens.access, tool, args),
        );
        expectMcpScopeDenial(
          await callPeopleReadTool(api, write.access, tool, args),
          readScope,
        );
      }
    },
  );

  test(
    'reading a tree, helper route and unread inbound source leaves receipts, inbox, trust, visibility and budgets intact',
    () async {
      final g = fixture();
      await g.token(g.boris);
      Future<JsonObject> snapshot() async => {
        for (final table in [
          'beacon_forward_edge',
          'inbox_item',
          'person_visible_set_cache',
          'person_mutual_visibility_cache',
          'person_field_first_seen',
          'constellation_anchor',
          'user_trust_edge',
          'trust_evidence',
          'trust_publish_queue',
          'vote_user',
          'user_contact',
          'agent_operation_effect',
          'agent_budget_usage',
        ])
          table: [
            for (final row in await g.api.oauth.query(
              'SELECT to_jsonb(t)::text FROM public.$table t ORDER BY 1',
            ))
              row.single,
          ],
      };
      final unread = await g.api.oauth.query(
        'SELECT recipient_read_at FROM public.beacon_forward_edge WHERE id = @id',
        {'id': g.ab},
      );
      expect(unread.single.single, isNull);
      final before = await snapshot();
      expect((await g.read(g.boris, treeTool))['items'], hasLength(6));
      expect(await snapshot(), before);
      expect(
        (await g.read(g.boris, treeTool, {'helper_id': g.vera}))['path'],
        hasLength(3),
      );
      expect(await snapshot(), before);
      expect((await g.read(g.boris, inboundTool))['items'], hasLength(1));
      expect(await snapshot(), before);
    },
  );
});
