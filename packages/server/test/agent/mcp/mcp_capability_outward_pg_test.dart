@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/invite_genealogy/invite_genealogy_node_key.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../grants/agent_grants_pg_fixture.dart';
import 'mcp_knowledge_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('capability_outward', (fixture) {
  for (final (tool, seed) in [
    ('tentura_capability_set_viewer_visible', false),
    ('tentura_seed_routing_attestation', true),
  ]) {
    test(
      '$tool needs approval, logs and charges once, and preserves trust and evidence',
      () async {
        final mcp = fixture();
        final people = PeopleReadPgFixture(mcp);
        final viewer = await KnowledgeViewer.create(
          mcp,
          await people.createUser('Organizer'),
        );
        final subject = await people.createUser('Helper');
        await people.voteFor(viewer.id, subject);
        if (seed) await seedDirectInvite(mcp, viewer.id, subject);

        Future<List<Object?>> visible() async {
          if (seed) {
            final prompt = await viewer.graph(
              'inviteSeedPromptState',
              'inviteSeedPromptState(subjectId: "$subject") { slugs }',
            );
            if (prompt case {'slugs': final List<Object?> slugs}) return slugs;
            fail('Expected seed prompt with slugs: $prompt');
          }
          final cues = await viewer.graph(
            'personCapabilityCues',
            'personCapabilityCues(subjectUserId: "$subject") { viewerVisible { slug } }',
          );
          if (cues case {'viewerVisible': final List<Object?> labels}) {
            return jsonRows(labels).map((item) => item['slug']).toList();
          }
          fail('Expected capability cues with viewerVisible: $cues');
        }

        expect(await visible(), isEmpty);
        final trust = await viewer.rows('user_trust_edge');
        // Preview against a different, subsequently revoked grant. A
        // previous approval cannot substitute for authorization at commit.
        final revoked = await KnowledgeViewer.create(mcp, viewer.id);
        final stale = {
          'operation_id': 'preview-before-revocation',
          'person_id': subject,
          'slugs': ['pets'],
        };
        expect(
          refusal(await revoked.call(tool, stale))['code'],
          'confirmation_required',
        );
        await mcp.expectMutationSuccess(
          viewer.jwt,
          revokeGrant(revoked.grant),
          'agentGrantRevoke',
        );
        expectMcpUnauthenticated(
          await revoked.call(tool, {...stale, 'confirm': true}),
        );
        expect(await revoked.usage(), 0);
        expect(await visible(), isEmpty);
        expect(await viewer.rows('user_trust_edge'), trust);

        // Use a single unit so a second operation exercises denial rather
        // than merely checking the bookkeeping for the first one.
        await mcp.oauth.query(
          '''
UPDATE public.agent_grant
SET policy = jsonb_set(policy, '{daily_outward_budget}', '1'::jsonb)
WHERE id = @grant::uuid
''',
          {'grant': viewer.grant},
        );
        const operation = 'approve-translation';
        final args = {
          'operation_id': operation,
          'person_id': subject,
          'slugs': ['translation'],
        };
        Future<List<Object?>> completed() async => [
          for (final row in await mcp.oauth.query(
            '''
SELECT operation_id FROM public.agent_operation
WHERE grant_id = @grant::uuid AND tool = @tool AND state = 'done'
''',
            {'grant': viewer.grant, 'tool': tool},
          ))
            row.single,
        ];
        Future<JsonObject> effect() async => {
          for (final table in [
            'person_capability_event',
            'capability_evidence_edge',
            'agent_operation_effect',
            'invite_seed_prompt_state',
            'user_trust_edge',
            'notification_outbox',
            'attention_occurrence',
            'beacon_activity_event',
          ])
            table: await viewer.rows(table),
          'budget': await viewer.usage(),
          'operations': await completed(),
        };
        final start = await effect();
        final challenge = refusal(await viewer.call(tool, args));
        expect(challenge, containsPair('code', 'confirmation_required'));
        expect(challenge, containsPair('operation_id', operation));
        expect(await effect(), start);
        expect(await visible(), isEmpty);
        final approved = {...args, 'confirm': true};
        final changed = refusal(
          await viewer.call(tool, {
            ...approved,
            'slugs': ['pets'],
          }),
        );
        expect(changed['code'], 'operation_id_reused');
        expect(await effect(), start);

        Future<Object?> commit() async {
          final result = requireResult(await viewer.call(tool, approved));
          expect(result['isError'], isNot(true), reason: '$result');
          return result['structuredContent'];
        }

        final result = await commit();
        expect(result, isNotNull);
        expect(await visible(), isEmpty);
        expect(await completed(), [operation]);
        expect(await viewer.usage(), 1);
        final applied = await effect();
        for (final table in [
          'user_trust_edge',
          'person_capability_event',
          'capability_evidence_edge',
          'invite_seed_prompt_state',
        ]) {
          expect(applied[table], start[table], reason: table);
        }
        expect(await commit(), result);
        expect(await effect(), applied);

        final second = {
          ...args,
          'operation_id': 'over-budget',
          'slugs': ['pets'],
        };
        final preview = refusal(await viewer.call(tool, second));
        expect(preview['code'], 'confirmation_required');
        expect(await effect(), applied);
        final denied = refusal(
          await viewer.call(tool, {...second, 'confirm': true}),
        );
        expect(denied['code'], 'rate_limited');
        expect(await effect(), applied);

        // Withdraw through the app; retrying the old call must not restore it.
        final mutation = seed
            ? 'seedRoutingAttestation'
            : 'capabilitySetViewerVisible';
        final key = seed ? 'subjectId' : 'subjectUserId';
        await mcp.expectMutationSuccess(
          viewer.jwt,
          'mutation { $mutation($key: "$subject", slugs: []) }',
          mutation,
        );
        expect(await visible(), isEmpty);
        expect(await commit(), result);
        expect(await visible(), isEmpty);
        expect(await viewer.usage(), 1);
        expect(await viewer.rows('user_trust_edge'), start['user_trust_edge']);
      },
    );
  }
});

// A real direct invitation and pending prompt are both required by the
// routing policy. This is a local ledger fixture, not a sent invitation.
Future<void> seedDirectInvite(
  McpPgFixture mcp,
  String owner,
  String subject,
) async {
  final invitation = generateId('I');
  await mcp.oauth.query(
    '''
INSERT INTO public.invitation (id, user_id, addressee_name)
VALUES (@invitation, @owner, 'Helper')
''',
    {'invitation': invitation, 'owner': owner},
  );
  String node(String user) =>
      InviteGenealogyNodeKey.derive(userId: user, env: getIt<Env>());
  await mcp.oauth.query(
    '''
INSERT INTO public.invite_genealogy
(descendant_node_key, ancestor_node_key, descendant_user_id, ancestor_user_id,
 invitation_id, ancestor_user_created_at, descendant_user_created_at, created_at)
SELECT @child, @parent, s.id, o.id, @invitation, o.created_at, s.created_at, s.created_at
FROM public."user" s, public."user" o WHERE s.id = @subject AND o.id = @owner
''',
    {
      'child': node(subject),
      'parent': node(owner),
      'owner': owner,
      'subject': subject,
      'invitation': invitation,
    },
  );
  await mcp.oauth.query(
    '''
INSERT INTO public.invite_seed_prompt_state
(inviter_user_id, invitee_user_id, state, updated_at) VALUES (@owner, @subject, 0, now())
''',
    {'owner': owner, 'subject': subject},
  );
}
