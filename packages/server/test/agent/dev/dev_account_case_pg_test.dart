@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/asserted_contact.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/dev_puppet_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';

import '../../../tool/mcp_conformance/probe.dart' show probeId;
import '../../support/disposable_pg_target.dart';
import '../client/agent_client_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart'
    show requireJsonMap, toolErrorDetails;
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';
import 'dev_user_tools_test_support.dart';

const _contactKeys = '1:dev-account-test-key';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_DEV_ACCOUNT_TEST_DB',
    defaultNamePrefix: 'tentura_test_dev_account',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }
  late DevPuppetPgFixture db;
  late DevMcpRouterFixture router;
  setUpAll(() async {
    db = DevPuppetPgFixture(
      await setUpAgentClientDatabase(
        target,
        isNeedInvite: true,
        contactMatchHmacKeys: _contactKeys,
        oauthPreloadEnabled: false,
      ),
    );
    router = await DevMcpRouterFixture.start(
      needInvite: true,
      contactMatchHmacKeys: _contactKeys,
    );
  });

  setUp(() async {
    // Tests have independent UTC quotas; account removal no longer resets them.
    await db.query('''
TRUNCATE public."user", public.invitation, public.dev_puppet_creation_day CASCADE
''');
  });

  test(
    'distinct run and key pairs with the same dashed spelling create separate puppets',
    () async {
      final first = await createDevUser(router, 'run-a', 'b');
      final second = await createDevUser(router, 'run', 'a-b');
      expect(second, isNot(first));
      expect(await createDevUser(router, 'run-a', 'b'), first);
    },
  );

  test(
    'invited signup records the inviter, claims the invite and befriends both users',
    () async {
      const run = 'invited-signup';
      final inviter = await createDevUser(router, run, 'inviter');
      final invitee = await createDevUser(
        router,
        run,
        'invitee',
        invitedBy: inviter,
      );
      expect(invitee, isNot(inviter));

      final invites = await db.query(
        '''
SELECT id, invited_id, accepted_at, invite_origin, beacon_id
FROM public.invitation WHERE user_id = @inviter
''',
        {'inviter': inviter},
      );
      expect(invites, [
        [isNotEmpty, invitee, isNotNull, 'new_account', null],
      ]);
      expect(
        await db.query(
          '''
SELECT ancestor_user_id, invitation_id FROM public.invite_genealogy
WHERE descendant_user_id = @invitee
''',
          {'invitee': invitee},
        ),
        [
          [inviter, invites.single[0]],
        ],
      );
      expect(
        await db.query(
          '''
SELECT subject, object FROM public.vote_user
WHERE ((subject = @inviter AND object = @invitee)
    OR (subject = @invitee AND object = @inviter)) AND amount > 0
''',
          {'inviter': inviter, 'invitee': invitee},
        ),
        unorderedEquals([
          [inviter, invitee],
          [invitee, inviter],
        ]),
      );
    },
  );

  test(
    'retry returns the original user without creating any more rows',
    () async {
      const run = 'idempotent-signup';
      final inviter = await createDevUser(router, run, 'inviter');
      final original = await createDevUser(
        router,
        run,
        'wren',
        invitedBy: inviter,
      );
      final afterFirst = await _writes(db);
      final invites = await _invites(db, inviter);

      expect(
        await createDevUser(router, run, 'wren', invitedBy: inviter),
        original,
      );
      expect(await _writes(db), afterFirst);
      expect(await _invites(db, inviter), invites);
    },
  );

  test(
    'creation does not adopt an account that owns its email credential',
    () async {
      const run = 'credential-owner';
      const key = 'wren';
      final email = devPuppetEmail(run, key);
      final inviter = (await addMcpPuppet(db, 'invite-owner')).user;
      final owner = await getIt<UserRepositoryPort>().createWithCredential(
        type: CredentialType.emailOtp,
        identifier: email,
        displayName: 'Existing account',
      );
      final before = await _writes(db);

      _refusal(await requestDevUser(router, run, key, invitedBy: inviter));
      expect(await _writes(db), before);
      expect(
        await db.query(
          '''
SELECT account_id FROM public.account_credential WHERE identifier = @email
''',
          {'email': email},
        ),
        [
          [owner.id],
        ],
      );

      // The exact same request must work once the conflicting credential is
      // absent. A generic refusal or a missing tool is not enough to pass.
      await db.query(
        'DELETE FROM public.account_credential WHERE account_id = @user',
        {'user': owner.id},
      );
      expect(
        await createDevUser(router, run, key, invitedBy: inviter),
        isNot(owner.id),
      );
    },
  );

  test(
    'creation does not link to an account with the same verified email contact',
    () async {
      const run = 'verified-email';
      const key = 'wren';
      final email = devPuppetEmail(run, key);
      final inviter = (await addMcpPuppet(db, 'invite-contact')).user;
      final userRepo = getIt<UserRepositoryPort>();
      final owner = await userRepo.createWithCredential(
        type: CredentialType.oidcGoogle,
        identifier: 'ordinary-google-account',
        displayName: 'Existing account',
        contacts: [
          AssertedContact.email(rawEmail: email, authoritative: true)!,
        ],
      );
      expect(
        await getIt<CredentialAuthCase>().emailIsRegistered(email),
        isTrue,
      );
      expect(
        await db.query(
          '''
SELECT 1 FROM public.account_credential WHERE identifier = @email
''',
          {'email': email},
        ),
        isEmpty,
      );
      final before = await _writes(db);

      _refusal(await requestDevUser(router, run, key, invitedBy: inviter));
      expect(await _writes(db), before);
      expect(
        await getIt<CredentialAuthCase>().emailIsRegistered(email),
        isTrue,
      );

      await db.query(
        'DELETE FROM public.account_verified_contact WHERE account_id = @user',
        {'user': owner.id},
      );
      expect(
        await createDevUser(router, run, key, invitedBy: inviter),
        isNot(owner.id),
      );
    },
  );

  test(
    'concurrent creates on separate connections return one account',
    () async {
      final other = await DevMcpRouterFixture.start(needInvite: true);
      const run = 'concurrent-signup';
      const key = 'wren';
      final before = await _writes(db);

      final ids = await Future.wait([
        createDevUser(router, run, key),
        createDevUser(other, run, key),
      ]);
      expect(ids[0], ids[1]);
      final after = await _writes(db);
      for (final table in [
        'user',
        'account_credential',
        'agent_grant',
        'dev_puppet',
      ]) {
        expect(
          after[table],
          before[table]! + 1,
          reason: 'One new row in $table',
        );
      }
      expect(
        await db.query(
          '''
SELECT user_id FROM public.dev_puppet WHERE run_id = @run AND key = @key
''',
          {'run': run, 'key': key},
        ),
        [
          [ids[0]],
        ],
      );
    },
    tags: ['multi-connection'],
  );

  test(
    'a late write failure undoes invited signup and all puppet writes',
    () async {
      final inviter = (await addMcpPuppet(db, 'invite-rollback')).user;
      await getIt<InvitationCase>().create(
        userId: inviter,
        addresseeName: 'Another guest',
      );
      final before = await _writes(db);
      final invites = await _invites(db, inviter);
      await _failAfterPuppetInsert(db);

      final failure = await requestDevUser(
        router,
        'rollback',
        'wren',
        invitedBy: inviter,
      );

      // Sequence changes survive transaction abort. This rules out false
      // positives from an early refusal (including an unregistered tool).
      expect(
        await db.query(
          'SELECT is_called FROM public.test_dev_signup_fault_seen',
        ),
        [
          [true],
        ],
        reason:
            'The write fault must run after the credential and consumed invite exist. Response: ${failure.body}',
      );
      if (failure.statusCode != 500) _refusal(failure);
      expect(await _writes(db), before);
      expect(await _invites(db, inviter), invites);
    },
  );

  test(
    'the UTC daily cap allows account 500 and refuses account 501 across runs',
    () async {
      await _seedQuotaBoundary(db);
      expect(await _todayCount(db), 499);
      const run = 'last-slot';
      const key = 'wren';
      final last = await createDevUser(router, run, key);
      expect(await _todayCount(db), 500);
      final atCap = await _writes(db);

      final refusal = _refusal(
        await requestDevUser(router, 'another-run', key),
      );
      expect(
        jsonEncode(refusal),
        matches(
          RegExp(
            r'rate.limit|quota|daily|cap.reached|cap.exceeded|\bcap\b|\b500\b',
            caseSensitive: false,
          ),
        ),
        reason: 'The refusal must identify the account cap.',
      );
      expect(await _writes(db), atCap);
      expect(await _todayCount(db), 500);
      expect(await createDevUser(router, run, key), last);
      expect(await _writes(db), atCap);
    },
  );

  for (final (length, withInvite) in [
    (2, false),
    (33, false),
    (2, true),
    (33, true),
  ]) {
    test(
      'display name length $length ${withInvite ? 'with' : 'without'} '
      'invited_by returns a validation error',
      () async {
        const run = 'name-length';
        final before = await _writes(db);
        final inviter = withInvite
            ? await createDevUser(router, run, 'inviter')
            : null;
        final body = _refusal(
          await requestDevUser(
            router,
            run,
            'bad-$length',
            displayName: _nameOfLength(length),
            invitedBy: inviter,
          ),
        );
        expect(body['code'], 'invalid_display_name');
        expect(
          body['message'] as String,
          contains('3–32'),
        );
        expect(await _writes(db), before);
      },
    );
  }

  test('display name lengths 3 and 32 succeed with invited_by', () async {
    final inviter = await createDevUser(router, 'name-boundary', 'inviter');
    await createDevUser(
      router,
      'name-boundary',
      'short',
      displayName: _nameOfLength(3),
      invitedBy: inviter,
    );
    await createDevUser(
      router,
      'name-boundary',
      'long',
      displayName: _nameOfLength(32),
      invitedBy: inviter,
    );
  });

  test('a successfully created dev account has no session', () async {
    final user = await createDevUser(router, 'sessionless-signup', 'wren');
    expect(await db.puppetRows(user), hasLength(1));
    expect(
      await db.query(
        '''
SELECT id FROM public.account_session WHERE account_id = @user
''',
        {'user': user},
      ),
      isEmpty,
    );
  });

  test('an ordinary account cannot be named as the inviter', () async {
    final inviter = await db.createUser();
    final before = await _writes(db);
    const run = 'inviter-check';
    const key = 'wren';

    _refusal(await requestDevUser(router, run, key, invitedBy: inviter));
    expect(await _writes(db), before);

    await db.createPuppet(inviter, run, 'inviter');
    expect(
      await createDevUser(router, run, key, invitedBy: inviter),
      isNot(inviter),
    );
  });

  test(
    'invite-only mode permits operator creation but still requires an invite for email signup',
    () async {
      final before = await _writes(db);
      const email = 'ordinary-signup@example.test';
      await expectLater(
        getIt<CredentialAuthCase>().resolveOrCreate(
          type: CredentialType.emailOtp,
          identifier: email,
          displayName: 'Ordinary signup',
        ),
        throwsA(isA<OidcInviteRequiredException>()),
      );
      expect(await _writes(db), before);

      final user = await createDevUser(router, 'invite-only', 'wren');
      expect(await db.puppetRows(user), hasLength(1));
    },
  );
}

// Snapshot the tables that a partially completed signup could leave behind.
Future<Map<String, int>> _writes(DevPuppetPgFixture db) async {
  final rows = await db.query('''
SELECT 'user', count(*) FROM public."user"
UNION ALL SELECT 'account_credential', count(*) FROM public.account_credential
UNION ALL SELECT 'account_verified_contact', count(*) FROM public.account_verified_contact
UNION ALL SELECT 'agent_grant', count(*) FROM public.agent_grant
UNION ALL SELECT 'dev_puppet', count(*) FROM public.dev_puppet
UNION ALL SELECT 'invitation', count(*) FROM public.invitation
UNION ALL SELECT 'invite_genealogy', count(*) FROM public.invite_genealogy
UNION ALL SELECT 'vote_user', count(*) FROM public.vote_user
UNION ALL SELECT 'account_session', count(*) FROM public.account_session
''');
  return {for (final row in rows) row[0]! as String: row[1]! as int};
}

Future<List<String>> _invites(DevPuppetPgFixture db, String inviter) async => [
  for (final row in await db.query(
    '''
SELECT to_jsonb(i)::text FROM public.invitation AS i WHERE i.user_id = @user ORDER BY i.id
''',
    {'user': inviter},
  ))
    row.single! as String,
];

Map<String, Object?> _refusal(http.Response response) {
  expect(response.statusCode, 200, reason: response.body);
  final envelope = requireJsonMap(jsonDecode(response.body));
  expect(envelope['jsonrpc'], '2.0');
  expect(envelope['id'], probeId);
  if (envelope['error'] case final Map<String, Object?> error) return error;
  final result = requireJsonMap(envelope['result']);
  expect(result['isError'], isTrue, reason: response.body);
  expect(result['structuredContent'], isNull);
  return toolErrorDetails(result);
}

String _nameOfLength(int length) => List.filled(length, 'x').join();

Future<void> _failAfterPuppetInsert(DevPuppetPgFixture db) async {
  await db.query('CREATE SEQUENCE public.test_dev_signup_fault_seen');
  await db.query(r'''
CREATE FUNCTION public.test_reject_dev_puppet() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.account_credential WHERE account_id = NEW.user_id)
     AND EXISTS (SELECT 1 FROM public.invitation
                 WHERE invited_id = NEW.user_id AND accepted_at IS NOT NULL) THEN
    PERFORM nextval('public.test_dev_signup_fault_seen');
  END IF;
  RAISE EXCEPTION 'Injected failure after writing the dev puppet';
END;
$$
''');
  await db.query('''
CREATE TRIGGER test_reject_dev_puppet AFTER INSERT ON public.dev_puppet
FOR EACH ROW WHEN (NEW.run_id = 'rollback')
EXECUTE FUNCTION public.test_reject_dev_puppet()
''');
}

Future<int> _todayCount(DevPuppetPgFixture db) async =>
    (await db.query('''
SELECT count(*) FROM public.dev_puppet
WHERE (created_at AT TIME ZONE 'UTC')::date = (now() AT TIME ZONE 'UTC')::date
''')).single.single!
        as int;

Future<void> _seedQuotaBoundary(DevPuppetPgFixture db) async {
  // The other 499 accounts use today's UTC date; one older account must not
  // count. Seed via SQL rather than making hundreds of requests to the router.
  await db.query('''
WITH accounts AS (
  INSERT INTO public."user" (id, public_key, created_at)
  SELECT 'U' || lpad(to_hex(n), 12, '0'), encode(sha256(n::text::bytea), 'base64'),
         now() - CASE WHEN n = 1 THEN interval '1 day' ELSE interval '0 days' END
  FROM generate_series(1, 500) AS n
  RETURNING id, created_at
), credentials AS (
  INSERT INTO public.account_credential (id, account_id, type, identifier, created_at)
  SELECT 'C' || substr(id, 2), id, 'email_otp',
         'dev-seeded-quota-' || lower(id) || '@test.tentura.local', created_at
  FROM accounts
), grants AS (
  INSERT INTO public.agent_grant (user_id, client_id, resource, scopes, policy, label, terms_version)
  SELECT a.id, 'qa-dev-operator', r.uri, r.scopes,
         '{"confirm_mode":"none","admission_mode":"any","daily_outward_budget":null}'::jsonb,
         'QA dev operator', 'test'
  FROM accounts AS a CROSS JOIN public.oauth_resource AS r
  WHERE r.uri = 'https://tentura.io/mcp'
  RETURNING id, user_id
)
INSERT INTO public.dev_puppet (user_id, grant_id, run_id, key, created_at)
SELECT a.id, g.id, 'seeded-quota', lower(a.id), a.created_at
FROM accounts AS a JOIN grants AS g ON g.user_id = a.id
''');
}
