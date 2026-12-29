@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_capability_outward_pg_test.dart' show seedDirectInvite;
import 'mcp_phantom_lifecycle_fixture.dart';
import 'mcp_transport_fixture.dart' show expectUnknownTool;

final actor = LifecycleActors();

Future<void> main() => McpPgFixture.register('invite_prompts', (fixture) {
  late KnowledgeViewer inviter;
  late KnowledgeViewer guest;
  setUp(() async {
    inviter = await actor(fixture(), 'Inviter', allScopes: true);
    guest = await actor(fixture(), 'Invitee', allScopes: true);
    await seedDirectInvite(fixture(), inviter.id, guest.id);
  });

  const fields = '{ inviterUserId inviteeUserId state slugs }';
  Future<void> check(
    KnowledgeViewer viewer,
    String subject, {
    String? state,
  }) async {
    expectUnknownTool(
      await viewer.call(promptStates, {
        'subject_ids': [subject],
      }),
    );
    final batch = await viewer.graph(
      'invitePromptStates',
      'invitePromptStates(subjectIds: ["$subject"]) $fields',
    );

    if (state == null) {
      expect(batch, isEmpty);
    } else {
      final single = await viewer.graph(
        'inviteSeedPromptState',
        'inviteSeedPromptState(subjectId: "$subject") $fields',
      );
      expect(batch, [single]);
      expect(single, containsPair('state', state));
      expect(
        single,
        containsPair('slugs', state == 'answered' ? ['pets'] : isEmpty),
      );
    }
  }

  Future<List<JsonObject>> ledger(String subject) => inviter.sql(
    '''
SELECT tag_slug, source_type, visibility, deleted_at IS NULL AS active
FROM public.person_capability_event
WHERE observer_user_id = @observer AND subject_user_id = @subject
ORDER BY tag_slug
''',
    {'observer': inviter.id, 'subject': subject},
  );

  test(
    'the invitee cannot see or answer the inviter’s private seed prompt',
    () async {
      await check(guest, inviter.id);
      expectUnknownTool(
        await guest.call(promptAnswer, {
          'operation_id': 'wrong-direction',
          'subject_id': inviter.id,
          'slugs': ['pets'],
        }),
      );
      expect(
        await guest.sql(
          'SELECT id FROM public.person_capability_event WHERE observer_user_id = @id',
          {'id': guest.id},
        ),
        isEmpty,
      );
      await check(inviter, guest.id, state: 'pending');
    },
  );

  test(
    'only the app can skip a prompt, without recording an attestation',
    () async {
      await check(inviter, guest.id, state: 'pending');
      expectUnknownTool(
        await inviter.call(promptSkip, {
          'operation_id': 'skip',
          'subject_id': guest.id,
        }),
      );
      await check(inviter, guest.id, state: 'pending');
      await inviter.mutate('inviteSeedPromptSkip', 'subjectId: "${guest.id}"');
      await check(inviter, guest.id, state: 'skipped');
      expect(await ledger(guest.id), isEmpty);
    },
  );

  test(
    'only an app answer creates an active attestation',
    () async {
      await check(inviter, guest.id, state: 'pending');
      expectUnknownTool(
        await inviter.call(promptAnswer, {
          'operation_id': 'answer',
          'confirm': true,
          'subject_id': guest.id,
          'slugs': ['pets'],
        }),
      );
      await check(inviter, guest.id, state: 'pending');
      expect(await ledger(guest.id), isEmpty);
      await inviter.mutate(
        'inviteSeedPromptAnswer',
        'subjectId: "${guest.id}", slugs:["pets"]',
      );
      await check(inviter, guest.id, state: 'answered');
      final other = await inviter.people.createUser('App invitee');
      await seedDirectInvite(fixture(), inviter.id, other);
      expect(
        await inviter.mutate(
          'inviteSeedPromptAnswer',
          'subjectId: "$other", slugs: ["pets"]',
        ),
        isTrue,
      );
      final expected = await ledger(other);
      expect(expected, [
        allOf(containsPair('tag_slug', 'pets'), containsPair('active', true)),
      ]);
      expect(await ledger(guest.id), expected);
      await check(inviter, other, state: 'answered');
    },
  );
});
