@Tags(['pg'])
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/repository/agent_auth_repository.dart';
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_outbox_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/port/agent_auth_repository_port.dart';
import 'package:tentura_server/domain/use_case/beacon_lifecycle_effects_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/domain/use_case/user_erasure_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/user_erasure_test_stack.dart';

const _scopes = ['tentura.read', 'people.write'];
const _redirect = 'https://garden.example.test/callback';
const _policy = {
  'confirm_mode': 'all_outward',
  'admission_mode': 'known_only',
  'daily_outward_budget': 37,
};
final _challenge = base64Url
    .encode(sha256.convert(utf8.encode('fixture verifier')).bytes)
    .replaceAll('=', '');

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_AGENT_AUTH_PERSISTENCE_TEST_DB',
    defaultNamePrefix: 'tentura_test_agent_auth',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late _AuthRows rows;
  late UserErasureCase erasure;
  late AgentAuthRepositoryPort repository;

  setUpAll(() async {
    final pg = await setUpDisposablePgWriter(target: target);
    final db = openDisposablePgDatabase(target);
    addTearDown(() => tearDownDisposablePgWriter(session: pg, drift: db));
    final clock = await pg.writer.execute("SELECT date_trunc('second', now())");
    rows = _AuthRows(pg.writer, clock.single.single as DateTime);
    repository = AgentAuthRepository(db);
    final logger = Logger('AgentAuthPersistencePgTest');
    erasure = buildUserErasureTestStack(
      db: db,
      userRepository: buildDefaultUserRepository(db),
      lifecycleEffects: BeaconLifecycleEffectsCase(
        BeaconHierarchyOutboxRepository(db),
        env: Env(environment: Environment.test),
        logger: logger,
      ),
      attention: TransactionalAttentionCase(
        MutatingUnitOfWork(db),
        AttentionDispatchRepository(db, logger),
      ),
      logger: logger,
    ).erasureCase;
  });

  test(
    'a fresh database registers one MCP resource with all consent scopes',
    () async {
      final resources = await rows.query(
        'SELECT uri, scopes FROM public.oauth_resource',
      );
      expect(resources, hasLength(1));
      final resource = resources.single;
      expect(resource[0], endsWith('/mcp'));
      expect(
        resource[1],
        unorderedEquals([
          'tentura.read',
          'profile.write',
          'discussions.read',
          'discussions.write',
          'people.write',
          'field.write',
          'requests.write',
          'admission.write',
          'trust.write',
        ]),
      );
    },
  );

  test(
    'global OAuth tables have no user FK and every owned table cascades from user',
    () async {
      const global = ['agent_client', 'oauth_resource', 'oauth_rate_limit'];
      const owned = [
        'agent_grant',
        'agent_token_family',
        'agent_token',
        'agent_auth_code',
      ];
      final tables = TypedValue(Type.textArray, [...global, ...owned]);
      final installed = await rows.query(
        '''
SELECT table_name FROM information_schema.tables
WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
  AND table_name = ANY(@tables::text[])
''',
        {
          'tables': TypedValue(Type.textArray, [
            ...global,
            ...owned,
            'oauth_authorize_tx',
          ]),
        },
      );
      final ownership = await rows.query(
        '''
WITH RECURSIVE auth_fks AS (
  SELECT source.table_name::text AS child, target.table_name::text AS parent,
         fk.delete_rule::text AS delete_rule
  FROM information_schema.referential_constraints fk
  JOIN information_schema.table_constraints source
    ON (source.constraint_catalog, source.constraint_schema, source.constraint_name)
     = (fk.constraint_catalog, fk.constraint_schema, fk.constraint_name)
  JOIN information_schema.constraint_table_usage target
    ON (target.constraint_catalog, target.constraint_schema, target.constraint_name)
     = (fk.constraint_catalog, fk.constraint_schema, fk.constraint_name)
  WHERE source.table_schema = 'public' AND target.table_schema = 'public'
    AND source.constraint_type = 'FOREIGN KEY'
    AND source.table_name = ANY(@tables::text[])
), cascades_from_user (table_name) AS (
  VALUES ('user'::text COLLATE "C")
  UNION
  SELECT fk.child FROM auth_fks fk
  JOIN cascades_from_user parent ON parent.table_name = fk.parent
  WHERE fk.delete_rule = 'CASCADE'
)
SELECT requested.table_name,
       ARRAY(SELECT delete_rule FROM auth_fks
             WHERE child = requested.table_name AND parent = 'user'),
       requested.table_name IN (SELECT table_name FROM cascades_from_user)
FROM unnest(@tables::text[]) AS requested(table_name)
''',
        {'tables': tables},
      );
      expect(
        installed.map((row) => row.single),
        unorderedEquals([...global, ...owned, 'oauth_authorize_tx']),
      );
      for (final row in ownership) {
        final table = row[0];
        if (global.contains(table)) {
          expect(row[1], isEmpty, reason: '$table has no foreign key to user');
          continue;
        }
        if (table == 'agent_grant') {
          expect(
            row[1],
            isNotEmpty,
            reason: 'A grant directly belongs to a user',
          );
        }
        expect(
          row[1],
          everyElement('CASCADE'),
          reason: '$table direct user FKs',
        );
        expect(row[2], isTrue, reason: '$table has a cascading path from user');
      }
    },
  );

  test(
    'token lookup follows an active grant and revocation preserves both grants',
    () async {
      final seed = await rows.seedGrant();
      final narrowGrant = await rows.grant(
        seed.user,
        seed.client,
        seed.resource,
        scopes: ['tentura.read'],
      );
      final grants = await repository.listGrants(seed.user);
      expect(
        grants.map((grant) => grant.consent.id),
        unorderedEquals([seed.grant, narrowGrant]),
      );
      expect(
        {for (final grant in grants) grant.consent.id: grant.consent.scopes},
        {
          seed.grant: _scopes,
          narrowGrant: ['tentura.read'],
        },
      );

      final family = await rows.family(seed.grant, seed.resource);
      final hash = await rows.token(family);
      final active = await repository.lookupByHash(hash);
      expect(active?.token.hash, hash);
      final expiryWindow = await rows.query(
        '''
SELECT expires_at > now() AND expires_at <= now() + interval '1 hour'
FROM public.agent_token WHERE token_hash = @hash
''',
        {'hash': hash},
      );
      expect(
        expiryWindow.single.single,
        isTrue,
        reason:
            'The fixture token should expire within one database-clock hour',
      );
      expect(active?.family.id, family);
      expect(active?.grant.consent.id, seed.grant);
      expect(active?.user.id, seed.user);
      expect(await repository.lookupByHash(_hash('unknown token')), isNull);

      final revokedAt = rows.fixtureTime;
      expect(
        await repository.revokeGrant(
          userId: seed.user,
          grantId: seed.grant,
          at: revokedAt,
        ),
        isTrue,
      );
      expect(await repository.lookupByHash(hash), isNull);
      expect((await repository.readToken(hash))?.familyId, family);
      final history = await repository.listGrants(
        seed.user,
        includeRevoked: true,
      );
      expect(
        {for (final grant in history) grant.consent.id: grant.revokedAt},
        {
          seed.grant: revokedAt,
          narrowGrant: null,
        },
      );
      expect(
        (await repository.listGrants(
          seed.user,
        )).map((grant) => grant.consent.id),
        [narrowGrant],
      );
    },
  );

  test(
    'the repository reads back registered clients, grant consent, and unused auth codes',
    () async {
      const verified = (
        id: 'https://garden.example.test/client',
        kind: 'cimd',
        verified: true,
      );
      const unverified = (id: 'native-garden', kind: 'dcr', verified: false);
      await repository.createClient(verified);
      await repository.createClient(unverified);
      expect(await repository.readClient(verified.id), verified);
      expect(await repository.readClient(unverified.id), unverified);

      final user = await rows.user();
      final resource = await rows.resource();
      expect(
        (await repository.readResource(resource))?.scopes,
        containsAll(_scopes),
      );
      final AgentConsent consent = (
        id: rows.newId(),
        userId: user,
        clientId: verified.id,
        resource: resource,
        scopes: _scopes,
        label: 'Garden planner',
        termsVersion: '2026-12',
        policy: (
          confirmMode: AgentConfirmMode.allOutward,
          admissionMode: AgentAdmissionMode.knownOnly,
          dailyOutwardBudget: 37,
        ),
      );
      await repository.createGrant(consent);
      final grant = (await repository.listGrants(user)).single;
      expect(grant.consent.id, consent.id);
      expect(grant.consent.userId, user);
      expect(grant.consent.clientId, verified.id);
      expect(grant.consent.resource, resource);
      expect(grant.consent.scopes, unorderedEquals(_scopes));
      expect(grant.consent.label, consent.label);
      expect(grant.consent.termsVersion, consent.termsVersion);
      expect(grant.consent.policy, consent.policy);
      final policyRow = (await rows.query(
        'SELECT policy FROM public.agent_grant WHERE id::text = @id',
        {'id': consent.id},
      )).single;
      expect(policyRow.single, _policy);
      expect(grant.createdAt, isA<DateTime>());
      expect(grant.lastUsedAt, isNull);
      expect(grant.revokedAt, isNull);

      final AgentAuthCode code = (
        hash: _hash('repository auth code'),
        clientId: verified.id,
        redirectUri: _redirect,
        codeChallenge: _challenge,
        resource: resource,
        scopes: _scopes,
        grantId: consent.id,
        expiresAt: rows.expiresAt,
        usedAt: null,
      );
      await repository.createCode(code);
      final stored = await repository.readCode(code.hash);
      expect(stored?.hash, code.hash);
      expect(stored?.clientId, verified.id);
      expect(stored?.redirectUri, _redirect);
      expect(stored?.codeChallenge, _challenge);
      expect(stored?.resource, resource);
      expect(stored?.scopes, unorderedEquals(_scopes));
      expect(stored?.grantId, consent.id);
      expect(stored?.expiresAt, rows.expiresAt);
      expect(stored?.usedAt, isNull);
    },
  );

  test(
    'erasing an account deletes its active and revoked authorization records and keeps another user’s',
    () async {
      final erased = await rows.seedGrant();
      final kept = await rows.seedGrant(client: erased.client);
      final revoked = await rows.grant(
        erased.user,
        erased.client,
        erased.resource,
      );
      // Seed a grant history record so erasure must remove it as well.
      await rows.query(
        'UPDATE public.agent_grant SET revoked_at = now() WHERE id::text = @id',
        {'id': revoked},
      );
      final erasedFamily = await rows.family(erased.grant, erased.resource);
      final revokedFamily = await rows.family(revoked, erased.resource);
      final keptFamily = await rows.family(kept.grant, kept.resource);
      final erasedToken = await rows.token(erasedFamily);
      final revokedToken = await rows.token(revokedFamily, kind: 'refresh');
      final keptToken = await rows.token(keptFamily);
      final erasedCode = await rows.code(erased);
      final keptCode = await rows.code(kept);

      Future<List<List<Object?>>> survivors() async => [
        for (final (table, key, values) in [
          ('user', 'id', [erased.user, kept.user]),
          ('agent_client', 'id', [kept.client]),
          ('agent_grant', 'id', [erased.grant, revoked, kept.grant]),
          (
            'agent_token_family',
            'id',
            [erasedFamily, revokedFamily, keptFamily],
          ),
          ('agent_token', 'token_hash', [erasedToken, revokedToken, keptToken]),
          ('agent_auth_code', 'code_hash', [erasedCode, keptCode]),
        ])
          (await rows.query(
            '''
SELECT $key::text FROM public."$table" WHERE $key::text = ANY(@values::text[])
''',
            {'values': TypedValue(Type.textArray, values)},
          )).map((row) => row.single).toList(),
      ];

      expect(await survivors(), [
        unorderedEquals([erased.user, kept.user]),
        [kept.client],
        unorderedEquals([erased.grant, revoked, kept.grant]),
        unorderedEquals([erasedFamily, revokedFamily, keptFamily]),
        unorderedEquals([erasedToken, revokedToken, keptToken]),
        unorderedEquals([erasedCode, keptCode]),
      ]);
      expect(await erasure.deleteById(id: erased.user), isTrue);
      expect(await survivors(), [
        [kept.user],
        [kept.client],
        [kept.grant],
        [keptFamily],
        [keptToken],
        [keptCode],
      ]);
    },
  );

  test(
    'a token can only be issued through a family with a registered resource',
    () async {
      const unknownResource = 'https://unknown.example.test/oauth-resource';
      final seed = await rows.seedGrant();
      final family = await rows.family(seed.grant, seed.resource);
      final token = await rows.token(family);
      final issued = await rows.query(
        '''
SELECT grant_row.resource, family.resource
FROM public.agent_token token
JOIN public.agent_token_family family ON family.id = token.family_id
JOIN public.agent_grant grant_row ON grant_row.id = family.grant_id
WHERE token.token_hash = @hash
''',
        {'hash': token},
      );
      expect(issued, [
        [seed.resource, seed.resource],
      ]);
      await expectLater(
        rows.grant(seed.user, seed.client, unknownResource),
        throwsA(_sqlState('23503')),
      );
      await expectLater(
        rows.family(seed.grant, unknownResource),
        throwsA(_sqlState('23503')),
      );
      await expectLater(
        rows.token(rows.newId()),
        throwsA(_sqlState('23503')),
      );
    },
  );

  test(
    'a token family keeps its issue-time scopes and resource after grant narrowing',
    () async {
      final seed = await rows.seedGrant();
      final familyId = rows.newId();
      await repository.createFamily((
        id: familyId,
        grantId: seed.grant,
        resource: seed.resource,
        scopes: _scopes,
      ));
      await rows.query(
        "UPDATE public.agent_grant SET scopes = ARRAY['tentura.read'] WHERE id::text = @grant",
        {'grant': seed.grant},
      );
      expect((await repository.listGrants(seed.user)).single.consent.scopes, [
        'tentura.read',
      ]);
      final stored = await repository.readFamily(familyId);
      expect(stored?.grantId, seed.grant);
      expect(stored?.scopes, unorderedEquals(_scopes));
      expect(stored?.resource, seed.resource);
    },
  );

  test(
    'tokens reject unknown kinds and preserve refresh rotation metadata',
    () async {
      final seed = await rows.seedGrant();
      final family = await rows.family(seed.grant, seed.resource);
      await expectLater(
        rows.token(family, kind: 'other'),
        throwsA(anyOf(_sqlState('23514'), _sqlState('22P02'))),
      );
      await rows.token(family);
      final successor = await rows.token(family, kind: 'refresh');
      final AgentToken spent = (
        hash: _hash('repository refresh token'),
        familyId: family,
        kind: AgentTokenKind.refresh,
        expiresAt: rows.expiresAt,
        rotatedTo: successor,
        graceUntil: rows.fixtureTime.add(const Duration(seconds: 30)),
        spentAt: rows.fixtureTime,
      );
      await repository.createToken(spent);
      expect(await repository.readToken(spent.hash), spent);
    },
  );

  test(
    'the same token hash cannot be reused across families and token kinds',
    () async {
      final seed = await rows.seedGrant();
      final firstFamily = await rows.family(seed.grant, seed.resource);
      final secondFamily = await rows.family(seed.grant, seed.resource);
      final hash = await rows.token(firstFamily);
      await expectLater(
        rows.token(secondFamily, kind: 'refresh', hash: hash),
        throwsA(_sqlState('23505')),
      );
      await rows.token(secondFamily, kind: 'refresh');
    },
  );

  test(
    'a pre-login authorization can bind to a session without blocking account erasure',
    () async {
      final client = await rows.client();
      final resource = await rows.resource();
      final request = (
        id: rows.newId(),
        clientId: client,
        redirectUri: _redirect,
        state: 'opaque state',
        codeChallenge: _challenge,
        resource: resource,
        scopes: _scopes,
        expiresAt: rows.expiresAt,
      );
      Future<void> checkTransaction(OAuthSessionBinding? binding) async {
        final stored = await repository.readAuthorization(request.id);
        expect(stored?.request.id, request.id);
        expect(stored?.request.clientId, client);
        expect(stored?.request.redirectUri, _redirect);
        expect(stored?.request.state, request.state);
        expect(stored?.request.codeChallenge, _challenge);
        expect(stored?.request.resource, resource);
        expect(stored?.request.scopes, unorderedEquals(_scopes));
        expect(stored?.request.expiresAt, rows.expiresAt);
        expect(stored?.binding, binding);
      }

      await repository.createAuthorization(request);
      await checkTransaction(null);

      final user = await rows.user();
      final session = 'S$user';
      final csrf = _hash('authorization CSRF');
      await rows.query(
        '''
INSERT INTO public.account_session (id, account_id, token_hash, expires_at)
VALUES (@id, @user, @hash, @expiry)
''',
        {
          'id': session,
          'user': user,
          'hash': _hash(session),
          'expiry': rows.expiresAt,
        },
      );
      final binding = (sessionId: session, userId: user, csrfHash: csrf);
      expect(await repository.bindAuthorization(request.id, binding), isTrue);
      await checkTransaction(binding);

      expect(await erasure.deleteById(id: user), isTrue);
      expect(
        await rows.query('SELECT id FROM public."user" WHERE id = @user', {
          'user': user,
        }),
        isEmpty,
      );
    },
  );
}

Matcher _sqlState(String code) =>
    isA<ServerException>().having((error) => error.code, 'SQLSTATE', code);
String _hash(String input) => sha256.convert(utf8.encode(input)).toString();

typedef _GrantSeed = ({
  String user,
  String client,
  String resource,
  String grant,
});

// SQL fixtures leave the production migration and PostgreSQL constraints in
// charge of persistence. Account deletion goes through the production case.
final class _AuthRows {
  _AuthRows(this.writer, this.fixtureTime);

  final Connection writer;
  final DateTime fixtureTime;

  DateTime get expiresAt => fixtureTime.add(const Duration(hours: 1));

  int _next = 0;
  int _nextUser = 0;

  String newId() =>
      '00000000-0000-4000-8000-${(++_next).toString().padLeft(12, '0')}';

  Future<Result> query(
    String sql, [
    Map<String, Object?> parameters = const {},
  ]) => writer.execute(Sql.named(sql), parameters: parameters);

  Future<String> resource() async =>
      (await query(
            "SELECT uri FROM public.oauth_resource WHERE uri LIKE '%/mcp'",
          )).single.single!
          as String;

  Future<String> user() async {
    final n = ++_nextUser;
    final id = 'Uagenta${n.toString().padLeft(5, '0')}';
    await query(
      '''
INSERT INTO public."user" (id, display_name, public_key) VALUES (@id, @id, @key)
''',
      {'id': id, 'key': pgTestPublicKey('agentauth', n)},
    );
    return id;
  }

  Future<String> client({String kind = 'cimd', bool verified = true}) async {
    final id = 'https://garden.example.test/clients/${++_next}';
    await query(
      '''
INSERT INTO public.agent_client (id, kind, verified) VALUES (@id, @kind, @verified)
''',
      {'id': id, 'kind': kind, 'verified': verified},
    );
    return id;
  }

  Future<_GrantSeed> seedGrant({String? client}) async {
    final owner = await user();
    final clientId = client ?? await this.client();
    final uri = await resource();
    return (
      user: owner,
      client: clientId,
      resource: uri,
      grant: await grant(owner, clientId, uri),
    );
  }

  Future<String> grant(
    String user,
    String client,
    String resource, {
    List<String> scopes = _scopes,
  }) async {
    final id = newId();
    await query(
      '''
INSERT INTO public.agent_grant
  (id, user_id, client_id, resource, scopes, label, terms_version, policy)
VALUES (@id, @user, @client, @resource, @scopes, 'Garden planner', '2026-12', @policy::jsonb)
''',
      {
        'id': id,
        'user': user,
        'client': client,
        'resource': resource,
        'scopes': TypedValue(Type.textArray, scopes),
        'policy': jsonEncode(_policy),
      },
    );
    return id;
  }

  Future<String> family(String grant, String resource) async {
    final familyId = newId();
    await query(
      '''
INSERT INTO public.agent_token_family (id, grant_id, resource, scopes)
VALUES (@id, @grant, @resource, @scopes)
''',
      {
        'id': familyId,
        'grant': grant,
        'resource': resource,
        'scopes': TypedValue(Type.textArray, _scopes),
      },
    );
    return familyId;
  }

  Future<String> token(
    String family, {
    String kind = 'access',
    String? hash,
  }) async {
    final tokenHash = hash ?? _hash('token ${++_next}');
    await query(
      '''
INSERT INTO public.agent_token (family_id, token_hash, kind, expires_at)
VALUES (@family, @hash, @kind, @expiry)
''',
      {'family': family, 'hash': tokenHash, 'kind': kind, 'expiry': expiresAt},
    );
    return tokenHash;
  }

  Future<String> code(_GrantSeed seed) async {
    final hash = _hash('auth code ${++_next}');
    await query(
      '''
INSERT INTO public.agent_auth_code
  (code_hash, grant_id, client_id, redirect_uri, code_challenge, resource, scopes, expires_at)
VALUES (@hash, @grant, @client, @redirect, @challenge, @resource, @scopes, @expiry)
''',
      {
        'hash': hash,
        'grant': seed.grant,
        'client': seed.client,
        'redirect': _redirect,
        'challenge': _challenge,
        'resource': seed.resource,
        'scopes': TypedValue(Type.textArray, _scopes),
        'expiry': expiresAt,
      },
    );
    return hash;
  }
}
