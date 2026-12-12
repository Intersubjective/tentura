@Tags(['pg'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/mcp/mcp_registry.dart';
import 'package:tentura_server/api/controllers/mcp/mcp_stub_controller.dart';
import 'package:tentura_server/api/controllers/mcp/mcp_tool_call.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/repository/agent_budget_repository.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/port/agent_auth_repository_port.dart';
import 'package:tentura_server/domain/use_case/agent_bearer_case.dart';
import 'package:tentura_server/domain/use_case/agent_resource_registry.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/pg_test_public_keys.dart';
import '../dev/dev_puppet_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

Future<void> main() {
  final method = McpTestMethod('test/record-dispatch');
  return McpPgFixture.register('bearer', (fixture) {
    group('MCP bearer authentication', () {
      for (final (label, token) in [
        ('a missing Authorization header', null),
        ('an unknown opaque token', newTokenFixtureValue()),
      ]) {
        test('challenges $label with the registered resource scopes', () async {
          final harness = fixture();
          // Keep a different scope set from the production seed so a hard-coded
          // challenge cannot satisfy this test.
          const scopes = ['tentura.read', 'trust.write'];
          final original = await harness.oauth.query(
            'SELECT scopes FROM public.oauth_resource WHERE uri = @uri',
            {'uri': harness.oauth.resource},
          );
          addTearDown(() async {
            await harness.oauth.query(
              'UPDATE public.oauth_resource SET scopes = @scopes WHERE uri = @uri',
              {
                'scopes': TypedValue(Type.textArray, original.single.single),
                'uri': harness.oauth.resource,
              },
            );
          });
          final changed = await harness.oauth.query(
            'UPDATE public.oauth_resource SET scopes = @scopes WHERE uri = @uri',
            {
              'scopes': TypedValue(Type.textArray, scopes),
              'uri': harness.oauth.resource,
            },
          );
          expect(changed.affectedRows, 1);
          final before = method.invocations;
          final response = await harness.probe.post(
            method.name,
            token: token,
            revision: '2025-11-25',
          );
          final metadata = await harness.probe.client.get(
            harness.probe.baseUrl.resolve(
              '/.well-known/oauth-protected-resource/mcp',
            ),
          );
          expect(metadata.statusCode, 200);
          final document = jsonDecode(metadata.body) as Map<String, Object?>;
          expect(document['resource'], harness.oauth.resource);
          expect(document['scopes_supported'], unorderedEquals(scopes));

          expect(response.statusCode, 401);
          requireNoRpcResult(response);
          expect(method.invocations, before);
          expect(
            response.headers['www-authenticate'],
            'Bearer resource_metadata="${harness.oauth.origin}'
            '/.well-known/oauth-protected-resource/mcp", '
            'scope="${scopes.join(' ')}"',
          );

          final issued = await harness.issue(scopes: ['tentura.read']);
          final authorized = await harness.probe.post(
            method.name,
            token: issued.access,
            revision: '2025-11-25',
          );
          expect(requireResult(authorized), containsPair('performed', true));
          expect(method.invocations, before + 1);
        });
      }

      test(
        'delivers the OAuth token family to tools even when the account has a familyless dev grant',
        () async {
          final harness = fixture();
          final store = DevPuppetPgFixture(harness.oauth.writer);
          final user = await store.createUser();
          final session = await harness.oauth.session(user: user);
          Future<({String access, String family, String grant})> issue(
            List<String> scopes,
          ) async {
            await harness.oauth.query('DELETE FROM public.oauth_authorize_tx');
            final code = await harness.oauth.approveCode(
              browserSession: session,
              scopes: scopes,
            );
            final tokens = await expectIssuedTokens(
              await harness.oauth.redeem(code),
            );
            final row = (await harness.oauth.query(
              '''
SELECT f.id::text, f.grant_id::text
FROM public.agent_token AS t JOIN public.agent_token_family AS f ON f.id = t.family_id
WHERE t.token_hash = @hash
''',
              {'hash': tokenHash(tokens.access)},
            )).single;
            return (
              access: tokens.access,
              family: row[0]! as String,
              grant: row[1]! as String,
            );
          }

          final auth = getIt<AgentAuthRepositoryPort>();
          final resources = AgentResourceRegistry(auth);
          final bearer = AgentBearerCase(auth);
          final origin = Uri.parse(harness.oauth.origin);
          final resource = await resources.resolve(origin.resolve('/mcp'));
          expect(resource, isNotNull);
          const toolName = 'test_bearer_identity';
          final controller = McpStubController(
            resource: origin.resolve('/mcp'),
            publicOrigin: origin,
            resources: resources,
            bearer: bearer,
            registry: McpRegistry(
              agentTools: {
                toolName: (agent) => McpTestTool(
                  toolName,
                  requiredScopes: const ['tentura.read'],
                  run: (_) => {
                    'familyId': agent.principal.familyId,
                    'userId': agent.principal.userId,
                    'grantId': agent.principal.grantId,
                  },
                ).entry,
              },
            ),
            toolCall: McpToolCall(
              () => throw StateError('A read tool must not open an operation'),
              AgentBudgetRepository(store.db),
              getIt<Env>().privateKey.seed,
            ),
          );
          final probe = createMcpProbe(
            controller.post,
            origin,
            requestContext: const {},
          );
          Future<void> expectOAuthFamily(
            ({String access, String family, String grant}) token,
          ) async {
            final principal = await bearer.resolve(token.access, resource!);
            expect(principal, isNotNull);
            expect(principal!.familyId, token.family);
            final response = await probe.post(
              'tools/call',
              token: token.access,
              revision: '2025-11-25',
              params: const {'name': toolName},
            );
            expect(requireResult(response)['structuredContent'], {
              'familyId': token.family,
              'userId': user,
              'grantId': token.grant,
            });
          }

          final existing = await issue(const ['tentura.read']);
          await expectOAuthFamily(existing);

          await store.createPuppet(user, 'oauth-coexistence', 'robin');
          final devGrant = await store.grantId(user);
          expect(devGrant, isNot(existing.grant));
          expect(
            await store.resolvePrincipal(user),
            isA<AgentPrincipal>()
                .having((principal) => principal.userId, 'user', user)
                .having((principal) => principal.grantId, 'dev grant', devGrant)
                .having(
                  (principal) => principal.familyId,
                  'dev family ID',
                  isNull,
                ),
          );
          expect(
            await store.query(
              'SELECT id FROM public.agent_token_family WHERE grant_id = @grant::uuid',
              {'grant': devGrant},
            ),
            isEmpty,
          );

          // A fresh consent and token exchange must still create an OAuth
          // family even when the account already has a familyless principal.
          final fresh = await issue(tokenScopes);
          expect(fresh.family, isNot(existing.family));
          expect(fresh.grant, isNot(devGrant));
          await expectOAuthFamily(existing);
          await expectOAuthFamily(fresh);
        },
      );

      test('rejects a token immediately after its grant is revoked', () async {
        final harness = fixture();
        final issued = await harness.issue();
        expect(await harness.oauth.lookupAccess(issued.access), isNotNull);
        await _revokeGrant(harness, issued.access);

        await harness.probe.expectUnauthorized(
          await harness.probe.post('ping', token: issued.access),
        );
      });

      test(
        'rejects an access token after refresh revocation while its grant is live',
        () async {
          final harness = fixture();
          final issued = await harness.issue();
          expect(await harness.oauth.lookupAccess(issued.access), isNotNull);
          final response = await harness.oauth.revoke(issued.refresh);
          expect(response.statusCode, 200);
          final states = await harness.oauth.query(
            '''
SELECT g.revoked_at IS NULL, f.revoked_at IS NOT NULL
FROM public.agent_grant AS g
JOIN public.agent_token_family AS f ON f.grant_id = g.id
JOIN public.agent_token AS t ON t.family_id = f.id
WHERE t.token_hash = @hash
''',
            {'hash': tokenHash(issued.access)},
          );
          expect(states.single, [true, true]);

          await harness.probe.expectUnauthorized(
            await harness.probe.post('ping', token: issued.access),
          );
        },
      );

      test(
        'rejects a live token issued for another registered resource',
        () async {
          final harness = fixture();
          final audience = harness.oauth.limitedResource;
          final issued = await harness.issue(
            audience: audience,
            scopes: ['tentura.read'],
          );
          expect(
            (await harness.oauth.lookupAccess(issued.access))?.family.resource,
            audience,
          );

          await harness.probe.expectUnauthorized(
            await harness.probe.post('ping', token: issued.access),
          );
        },
      );

      test(
        'keeps app and agent bearer credentials on their own APIs',
        () async {
          final harness = fixture();
          final probe = harness.probe;
          final user = generateId('U');
          await harness.oauth.query(
            'INSERT INTO public."user" (id, display_name, public_key) '
            'VALUES (@id, @id, @key)',
            {'id': user, 'key': pgTestPublicKey('mcpappsession', 1)},
          );
          final browser = await harness.oauth.session(user: user);
          final sessionToken = await probe.client.post(
            probe.baseUrl.resolve('/api/v2/session/access-token'),
            headers: {'cookie': browser.cookie},
          );
          expect(sessionToken.statusCode, 200);
          final jwt =
              (jsonDecode(sessionToken.body)
                      as Map<String, Object?>)['access_token']!
                  as String;
          final jwtHeader =
              jsonDecode(
                    utf8.decode(
                      base64Url.decode(
                        base64Url.normalize(jwt.split('.').first),
                      ),
                    ),
                  )
                  as Map<String, Object?>;
          expect(jwtHeader['alg'], 'EdDSA');

          final issued = await harness.issue();
          for (final (token, status) in [
            (jwt, equals(200)),
            (issued.access, inInclusiveRange(400, 499)),
          ]) {
            final graphql = await probe.client.post(
              probe.baseUrl.resolve('/api/v2/graphql'),
              headers: {
                'authorization': 'Bearer $token',
                'content-type': 'application/json',
              },
              body: jsonEncode({'query': '{ __typename }'}),
            );
            expect(graphql.statusCode, status);
          }

          await probe.expectUnauthorized(await probe.post('ping', token: jwt));
        },
      );

      test(
        'the running server passes conformance checks for live and revoked tokens',
        () async {
          final harness = fixture();
          final revoked = await harness.issue();
          await _revokeGrant(harness, revoked.access);
          await harness.oauth.query('DELETE FROM public.oauth_authorize_tx');
          final live = await harness.issue();
          final baseUrl = await _startLocalServer(harness);

          final process = await Process.start(
            Platform.resolvedExecutable,
            [
              'run',
              'tool/mcp_conformance/main.dart',
              '--base-url',
              baseUrl.toString(),
            ],
            environment: {
              'MCP_CONFORMANCE_ACCESS_TOKEN': live.access,
              'MCP_CONFORMANCE_REVOKED_GRANT_TOKEN': revoked.access,
            },
          );
          addTearDown(process.kill);
          final output = process.stdout.transform(utf8.decoder).join();
          final errors = process.stderr.transform(utf8.decoder).join();
          final code = await process.exitCode.timeout(
            const Duration(seconds: 20),
          );
          expect(code, 0, reason: await errors);
          expect(
            (await output)
                .split('\n')
                .where((line) => line.startsWith('PASS ')),
            hasLength(5),
          );
        },
        timeout: const Timeout(Duration(seconds: 70)),
      );
    });

    group('MCP grant activity', () {
      test('records use of the grant after an authenticated ping', () async {
        final harness = fixture();
        final issued = await harness.issue();
        final before = await _lastUsed(harness, issued.access);
        final requestStart =
            (await harness.oauth.query(
                  'SELECT clock_timestamp()',
                )).single.single!
                as DateTime;

        await harness.probe.ping(issued.access);

        final after = await _lastUsed(harness, issued.access);
        expect(after, isNotNull);
        expect(after!.isBefore(requestStart), isFalse);
        if (before != null) expect(after.isAfter(before), isTrue);
      });

      test(
        'leaves recorded activity unchanged when invalid credentials are refused',
        () async {
          final harness = fixture();
          final issued = await harness.issue();
          await harness.probe.ping(issued.access);
          final recorded = await _lastUsed(harness, issued.access);
          expect(recorded, isNotNull);

          for (final credential in [newTokenFixtureValue(), issued.refresh]) {
            final response = await harness.probe.post(
              'ping',
              token: credential,
            );
            expect(response.statusCode, 401);
            expect(await _lastUsed(harness, issued.access), recorded);
          }

          final changed = await harness.oauth.query(
            '''
UPDATE public.agent_token SET expires_at = clock_timestamp() - interval '1 minute'
WHERE token_hash = @hash
''',
            {'hash': tokenHash(issued.access)},
          );
          expect(changed.affectedRows, 1);
          final response = await harness.probe.post(
            'ping',
            token: issued.access,
          );
          expect(response.statusCode, 401);
          expect(await _lastUsed(harness, issued.access), recorded);
        },
      );
    });
  }, requestContext: method.requestContext);
}

Future<void> _revokeGrant(McpPgFixture harness, String token) async {
  final changed = await harness.oauth.query(
    '''
UPDATE public.agent_grant AS g SET revoked_at = clock_timestamp()
FROM public.agent_token_family AS f JOIN public.agent_token AS t
  ON t.family_id = f.id
WHERE g.id = f.grant_id AND t.token_hash = @hash AND f.revoked_at IS NULL
''',
    {'hash': tokenHash(token)},
  );
  expect(changed.affectedRows, 1);
}

Future<DateTime?> _lastUsed(McpPgFixture harness, String token) async {
  final rows = await harness.oauth.query(
    '''
SELECT g.last_used_at
FROM public.agent_grant AS g
JOIN public.agent_token_family AS f ON f.grant_id = g.id
JOIN public.agent_token AS t ON t.family_id = f.id
WHERE t.token_hash = @hash
''',
    {'hash': tokenHash(token)},
  );
  return rows.single.single as DateTime?;
}

Future<Uri> _startLocalServer(McpPgFixture harness) async {
  final env = getIt<Env>();
  await harness.oauth.query('CREATE EXTENSION IF NOT EXISTS pgmer2');
  // Model an already initialized graph, as in the server startup tests.
  // Boot must not rebuild the MeritRank graph shared by disposable databases.
  await harness.oauth.query('''
UPDATE public.trust_cutover_state
SET status = 'done', ban_walls_at = now()
WHERE id = 1
''');
  await harness.oauth.query('''
CREATE OR REPLACE FUNCTION public.meritrank_init() RETURNS integer
LANGUAGE sql STABLE AS 'SELECT 0'
''');
  final process = await Process.start(
    Platform.resolvedExecutable,
    ['run', 'bin/tentura.dart'],
    includeParentEnvironment: false,
    environment: {
      'ENVIRONMENT': 'dev',
      'AGENT_API_ENABLED': 'true',
      'SERVER_NAME': harness.oauth.origin,
      'IMAGE_SERVER': harness.oauth.origin,
      'HOST': '127.0.0.1',
      'PORT': '0',
      'WORKERS_COUNT': '1',
      'TASK_DELAY': '3600',
      'POSTGRES_HOST': env.pgHost,
      'POSTGRES_PORT': '${env.pgPort}',
      'POSTGRES_DBNAME': env.pgDatabase,
      'POSTGRES_USERNAME': env.pgUsername,
      'POSTGRES_PASSWORD': env.pgPassword,
      'POSTGRES_MAXCONN': '1',
    },
  );
  final ready = Completer<Uri>();
  final output = StringBuffer();
  final listen = RegExp(r'web server listen \[127\.0\.0\.1:(\d+)\]');
  final drained = Future.wait([
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach(
          (line) {
            output.writeln(line);
            final match = listen.firstMatch(line);
            if (match != null && !ready.isCompleted) {
              ready.complete(Uri.parse('http://127.0.0.1:${match[1]}'));
            }
          },
        ),
    process.stderr.transform(utf8.decoder).forEach(output.write),
  ]);
  addTearDown(() async {
    process.kill(ProcessSignal.sigkill);
    await process.exitCode.timeout(const Duration(seconds: 5));
    await drained.timeout(const Duration(seconds: 5));
  });
  return Future.any([
    ready.future,
    process.exitCode.then((code) async {
      await drained;
      fail('Server exited before listening (exit $code).\n$output');
    }),
  ]).timeout(
    const Duration(seconds: 35),
    onTimeout: () => fail('Server did not start listening.\n$output'),
  );
}
