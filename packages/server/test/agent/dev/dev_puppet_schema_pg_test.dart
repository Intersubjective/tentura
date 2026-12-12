@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/user_erasure_case.dart';

import '../token/oauth_token_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';

Future<void> main() => DevPuppetPgFixture.register('schema', (fixture) {
  test(
    'migrations seed the global dev operator before client registration',
    () async {
      final store = fixture();
      final clients = await store.query(
        '''
SELECT c.id, to_jsonb(c)->>'user_id', to_jsonb(c)->>'owner_id'
FROM public.agent_client AS c WHERE c.id = @client
''',
        {'client': devOperatorClient},
      );
      // This fixture never calls client registration.
      expect(clients, [
        [devOperatorClient, null, null],
      ]);
    },
  );

  test(
    'erasing a puppet deletes its registration, grant and login links',
    () async {
      final store = fixture();
      final erased = await store.createUser();
      final retained = await store.createUser();
      await store.createPuppet(erased, 'erasure', 'erased');
      await store.createPuppet(retained, 'erasure', 'retained');
      final erasedGrant = await store.grantId(erased);
      final retainedGrant = await store.grantId(retained);
      for (final (user, used) in [
        (erased, false),
        (erased, true),
        (retained, false),
      ]) {
        await store.query(
          '''
INSERT INTO public.dev_login_link (token_hash, user_id, expires_at, used_at)
VALUES (@hash, @user, now() + interval '10 minutes', CASE WHEN @used THEN now() END)
''',
          {
            'hash': tokenHash(newTokenFixtureValue()),
            'user': user,
            'used': used,
          },
        );
      }

      Future<List<Object?>> counts(String user, String grant) async =>
          (await store.query(
            '''
SELECT (SELECT count(*) FROM public.dev_puppet WHERE user_id = @user),
       (SELECT count(*) FROM public.agent_grant WHERE id = @grant::uuid),
       (SELECT count(*) FROM public.dev_login_link WHERE user_id = @user)
''',
            {'user': user, 'grant': grant},
          )).single;

      expect(await counts(erased, erasedGrant), [1, 1, 2]);
      expect(await counts(retained, retainedGrant), [1, 1, 1]);
      expect(await getIt<AccountErasureCase>().deleteById(id: erased), isTrue);
      expect(await counts(erased, erasedGrant), [0, 0, 0]);
      expect(await counts(retained, retainedGrant), [1, 1, 1]);
    },
  );

  for (final reuseUser in [true, false]) {
    test(
      reuseUser
          ? 'a user cannot be registered as a puppet with a second grant'
          : 'two puppet users cannot share one grant',
      () async {
        final store = fixture();
        final user = await store.createUser();
        final other = await store.createUser();
        // Test the database keys without relying on the repository to reject
        // the duplicate. Use real grant rows for both insert attempts.
        expect(
          (await store.query(
            "SELECT to_regclass('public.dev_puppet') IS NOT NULL",
          )).single.single,
          isTrue,
          reason: 'Migrations must install the puppet registration table.',
        );
        Future<String> insertGrant(String owner) async =>
            (await store.query(
                  '''
INSERT INTO public.agent_grant (user_id, client_id, resource, scopes, policy, label, terms_version)
SELECT @user, @client, uri, scopes, '{}'::jsonb, 'Test grant', 'test-terms'
FROM public.oauth_resource WHERE uri LIKE '%/mcp'
RETURNING id::text
''',
                  {'user': owner, 'client': devOperatorClient},
                )).single.single!
                as String;
        Future<void> addPuppet(String owner, String grant, String key) async {
          await store.query(
            '''
INSERT INTO public.dev_puppet (user_id, grant_id, run_id, key)
VALUES (@user, @grant::uuid, @run, @key)
''',
            {
              'user': owner,
              'grant': grant,
              'run': reuseUser ? 'one-per-user' : 'one-per-grant',
              'key': key,
            },
          );
        }

        final grant = await insertGrant(user);
        final attemptedGrant = reuseUser ? await insertGrant(user) : grant;
        await addPuppet(user, grant, 'initial');
        await expectLater(
          addPuppet(reuseUser ? user : other, attemptedGrant, 'second'),
          throwsA(uniqueViolation),
        );
        expect(await store.grantId(user), grant);
        expect(await store.puppetRows(other), isEmpty);
      },
    );
  }
});
