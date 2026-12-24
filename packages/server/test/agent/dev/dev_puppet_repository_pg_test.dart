@Tags(['pg'])
library;

import 'package:drift/drift.dart' show Variable;
import 'package:postgres/postgres.dart' show ServerException;
import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';

import 'dev_puppet_pg_fixture.dart';

Future<void> main() => DevPuppetPgFixture.register('repository', (fixture) {
  test(
    'a new puppet gets the registered MCP scopes and a familyless dev grant',
    () async {
      final store = fixture();
      final user = await store.createUser();
      const run = 'defaults';
      const key = 'robin';
      await store.createPuppet(user, run, key);

      final registered = (await store.query(
        "SELECT uri, scopes FROM public.oauth_resource WHERE uri LIKE '%/mcp'",
      )).single;
      final grant = (await store.query(
        '''
SELECT g.id::text, g.user_id, g.client_id, g.resource, g.scopes, g.policy,
       (SELECT count(*) FROM public.agent_token_family WHERE grant_id = g.id)
FROM public.agent_grant AS g WHERE g.user_id = @user
''',
        {'user': user},
      )).single;
      expect(grant, [
        isA<String>().having((id) => id, 'grant id', isNotEmpty),
        user,
        devOperatorClient,
        registered[0],
        unorderedEquals(registered[1]! as List<Object?>),
        allOf(
          containsPair('confirm_mode', 'none'),
          containsPair('admission_mode', 'any'),
          containsPair('daily_outward_budget', null),
        ),
        0,
      ]);
      expect(await store.puppetRows(user), [
        [grant[0], run, key],
      ]);
    },
  );

  test(
    'rolling back the caller transaction removes both the puppet and its grant',
    () async {
      final store = fixture();
      final user = await store.createUser();
      final abort = StateError('The caller aborted account creation');
      await expectLater(
        store.withTransaction<void>((tx) async {
          await store.createGrantAndPuppet(tx, user, 'rolled-back', 'robin');
          final counts = await tx
              .customSelect(
                r'''
SELECT (SELECT count(*) FROM public.agent_grant WHERE user_id = $1) AS grants,
       (SELECT count(*) FROM public.dev_puppet WHERE user_id = $1) AS puppets
''',
                variables: [Variable(user)],
              )
              .getSingle();
          expect(counts.read<int>('grants'), 1);
          expect(counts.read<int>('puppets'), 1);
          throw abort;
        }),
        throwsA(same(abort)),
      );
      expect(await store.puppetRows(user), isEmpty);
      expect(await store.grantRows(user), isEmpty);
    },
  );

  test(
    'a duplicate run and key cannot replace the original puppet or leave a second grant',
    () async {
      final store = fixture();
      final first = await store.createUser();
      final second = await store.createUser();
      const run = 'duplicate-key';
      const key = 'robin';
      await store.createPuppet(first, run, key);
      final originalPuppet = (await store.puppetRows(first)).single;
      final originalGrant = await store.grantRows(first);
      expect(originalGrant, hasLength(1));

      // Identify the database's key by its columns, not by a migration's
      // choice of name. A violation on either single-column key is not enough.
      final pairKeys = await store.query('''
SELECT c.conname
FROM pg_constraint AS c
WHERE c.conrelid = 'public.dev_puppet'::regclass AND c.contype = 'u'
  AND ARRAY(
    SELECT a.attname::text
    FROM pg_attribute AS a
    WHERE a.attrelid = c.conrelid AND a.attnum = ANY(c.conkey)
    ORDER BY a.attname
  ) = ARRAY['key', 'run_id']
''');
      expect(
        pairKeys,
        isNotEmpty,
        reason: 'Puppet keys are unique within each run.',
      );
      await expectLater(
        store.createPuppet(second, run, key),
        throwsA(
          allOf(
            uniqueViolation,
            isA<ServerException>().having(
              (error) => error.constraintName,
              'violated constraint',
              isIn(pairKeys.map((row) => row.single)),
            ),
          ),
        ),
      );

      expect(await store.puppetRows(first), [originalPuppet]);
      expect(await store.grantRows(first), originalGrant);
      expect(await store.puppetRows(second), isEmpty);
      expect(await store.grantRows(second), isEmpty);

      // The refusal is specific to the pair, not the user, run or key alone.
      await store.createPuppet(second, run, 'another-key');
      final third = await store.createUser();
      await store.createPuppet(third, 'another-run', key);
      expect(await store.grantId(second), isNot(originalPuppet[0]));
      expect(await store.grantId(third), isNot(originalPuppet[0]));
    },
  );

  test('a puppet resolves to its own stable, familyless principal', () async {
    final store = fixture();
    final user = await store.createUser();
    await store.createPuppet(user, 'principal', 'robin');
    final grantId = await store.grantId(user);
    final grant = (await store.grants.list(user)).single.grant;

    final first = await store.resolvePrincipal(user);
    final second = await store.resolvePrincipal(user);
    for (final principal in [first, second]) {
      expect(
        principal,
        isA<AgentPrincipal>()
            .having((p) => p.familyId, 'family id', isNull)
            .having((p) => p.userId, 'user id', user)
            .having((p) => p.grantId, 'grant id', grantId)
            .having((p) => p.clientId, 'client id', devOperatorClient)
            .having(
              (p) => p.effectiveScopes,
              'effective scopes',
              unorderedEquals(grant.consent.scopes),
            )
            .having(
              (p) => p.policy.confirmMode,
              'confirmation mode',
              AgentConfirmMode.none,
            ),
      );
    }
  });

  test(
    'principal resolution refuses an ordinary account as not a puppet',
    () async {
      final store = fixture();
      final user = await store.createUser();
      await expectPrincipalRefusal(store.resolvePrincipal(user), 'notPuppet');
    },
  );

  test(
    'revocation through Sign-ins and access prevents further principal resolution',
    () async {
      final store = fixture();
      final user = await store.createUser();
      await store.createPuppet(user, 'revocation', 'robin');
      final grantId = await store.grantId(user);
      expect(
        await store.resolvePrincipal(user),
        isA<AgentPrincipal>().having((p) => p.grantId, 'grant id', grantId),
      );

      expect(await store.grants.revoke(user, grantId), isTrue);
      await expectPrincipalRefusal(
        store.resolvePrincipal(user),
        'devGrantRevoked',
      );
    },
  );

  test(
    'principal resolution sees a grant policy edit on the next call',
    () async {
      final store = fixture();
      final user = await store.createUser();
      await store.createPuppet(user, 'edit-policy', 'robin');
      final grantId = await store.grantId(user);
      final grant = (await store.grants.list(user)).single.grant;
      final before = await store.resolvePrincipal(user);
      expect(
        before,
        isA<AgentPrincipal>().having(
          (p) => p.policy.confirmMode,
          'initial confirmation',
          AgentConfirmMode.none,
        ),
      );

      const AgentGrantPolicy edited = (
        confirmMode: AgentConfirmMode.allOutward,
        admissionMode: AgentAdmissionMode.any,
        dailyOutwardBudget: 10,
      );
      expect(
        await store.grants.update(
          user,
          grantId,
          grant.consent.scopes,
          edited,
          grant.version,
        ),
        isTrue,
      );

      expect(
        await store.resolvePrincipal(user),
        isA<AgentPrincipal>()
            .having((p) => p.grantId, 'same grant id', grantId)
            .having((p) => p.policy, 'updated policy', edited),
      );
    },
  );

  test(
    'Sign-ins and access lists the active dev operator grant for its puppet',
    () async {
      final store = fixture();
      final user = await store.createUser();
      await store.createPuppet(user, 'grant-list', 'robin');
      final grantId = await store.grantId(user);

      final visible = await store.grants.list(user);
      expect(visible.map((row) => row.grant.consent.id), [grantId]);
      expect(visible.single.grant.consent.clientId, devOperatorClient);
      expect(visible.single.grant.revokedAt, isNull);
    },
  );
});
