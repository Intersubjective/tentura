@Tags(['pg'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/env.dart';

import '../agent/client/agent_client_pg_fixture.dart';
import '../support/disposable_pg_target.dart';

const _authorizationServer = '/.well-known/oauth-authorization-server';
const _protectedResource = '/.well-known/oauth-protected-resource';
const _secondResourcePath = '/calendar';
const _canonicalResource = 'https://tentura.io/mcp';
const _defaultScopes = [
  'tentura.read',
  'profile.write',
  'discussions.read',
  'discussions.write',
  'people.write',
  'field.write',
  'requests.write',
  'admission.write',
  'trust.write',
];
const _customScopes = ['tentura.read', 'discussions.read'];

const _endpointPaths = {
  'authorization_endpoint': '/oauth/authorize',
  'token_endpoint': '/oauth/token',
  'registration_endpoint': '/oauth/register',
  'revocation_endpoint': '/oauth/revoke',
};

DisposablePgTarget _target(String name) =>
    DisposablePgTarget.fromNamedEnvironment(
      envVarName: 'TENTURA_AGENT_DISCOVERY_TEST_DB',
      defaultNamePrefix: 'tentura_test_agent_discovery_$name',
    );

Future<Result> _resourceRows(Connection writer, String uri) => writer.execute(
  Sql.named('SELECT uri, scopes FROM public.oauth_resource WHERE uri = @uri'),
  parameters: {'uri': uri},
);

Future<void> main() async {
  final enabledTarget = _target('on');
  final skip = await pgSkipReason(enabledTarget);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late Handler handler;

  Future<Response> send(String method, String path, {Uri? serverUri}) async =>
      handler(
        Request(method, (serverUri ?? agentClientTestOrigin).resolve(path)),
      );

  Future<Map<String, Object?>> getMetadata(
    String path, {
    Uri? serverUri,
  }) async {
    final response = await send('GET', path, serverUri: serverUri);
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: 'GET $path returned $body');
    expect(
      response.headers['content-type']?.split(';').first.trim(),
      'application/json',
      reason: 'GET $path response media type',
    );
    final metadata = jsonDecode(body);
    expect(metadata, isA<Map<String, Object?>>());
    return metadata as Map<String, Object?>;
  }

  Future<void> startRouter() async {
    handler = (await getIt.getAsync<RootRouter>()).routeHandler();
  }

  group('OAuth discovery on a fresh database', () {
    final serverUri = agentClientTestOrigin;
    final origin = serverUri.origin;
    final resource = '$origin/mcp';

    Connection Function() provision(DisposablePgTarget target) {
      late Connection writer;
      setUpAll(() async {
        writer = await setUpAgentClientDatabase(target, serverUri: serverUri);
      });
      return () => writer;
    }

    group('startup registration before any discovery request', () {
      final writer = provision(_target('fresh'));

      test(
        'startup preserves the canonical resource and its default scopes',
        () async {
          await startRouter();
          final canonical = await _resourceRows(writer(), _canonicalResource);
          expect(canonical, hasLength(1));
          expect(canonical.single[1], unorderedEquals(_defaultScopes));
        },
      );

      test(
        'startup registers exactly one local MCP resource with canonical scopes',
        () async {
          await startRouter();
          final canonical = await _resourceRows(writer(), _canonicalResource);
          final local = await _resourceRows(writer(), resource);
          expect(
            local,
            hasLength(1),
            reason: 'startup should register $resource',
          );
          expect(local.single[0], resource);
          expect(
            local.single[1],
            unorderedEquals(canonical.single[1]! as List),
          );
        },
      );
    });

    group('protected resource endpoints', () {
      provision(_target('fresh_discovery'));
      setUpAll(startRouter);

      for (final path in [_protectedResource, '$_protectedResource/mcp']) {
        test(
          'GET $path advertises the local MCP resource and default scopes',
          () async {
            final metadata = await getMetadata(
              path,
              serverUri: serverUri,
            );
            expect(metadata['resource'], resource);
            expect(metadata['authorization_servers'], [origin]);
            expect(
              metadata['scopes_supported'],
              unorderedEquals(_defaultScopes),
            );
          },
        );
      }
    });

    group('repeated server startup', () {
      final target = _target('fresh_restart');
      final writer = provision(target);

      test(
        'restarting against the same database leaves one local MCP resource',
        () async {
          final configuredUri = getIt<Env>().serverUri;
          await startRouter();
          final afterFirstStartup = await _resourceRows(writer(), resource);

          await getIt.reset();
          await configureAgentClientTestDependencies(
            target.databaseEnv,
            serverUri: configuredUri,
          );
          await startRouter();

          final afterRestart = await _resourceRows(writer(), resource);
          expect(
            afterRestart,
            hasLength(1),
            reason: 'after the second startup',
          );
          expect(
            afterFirstStartup,
            hasLength(1),
            reason: 'after the first startup',
          );
        },
      );
    });
  });

  for (final (label, path, targetName) in [
    ('a trailing slash', '/', 'trailing_slash'),
    ('a path', '/nested/path', 'nested_path'),
  ]) {
    group('OAuth discovery for a server URI with a port and $label', () {
      const origin = 'https://dev.tentura.test:8443';
      const resource = '$origin/mcp';
      final serverUri = Uri.parse('$origin$path');
      late Connection writer;

      setUpAll(() async {
        writer = await setUpAgentClientDatabase(
          _target(targetName),
          serverUri: serverUri,
        );
        handler = (await getIt.getAsync<RootRouter>()).routeHandler();
      });

      test('startup registers the MCP resource at the origin', () async {
        expect(
          await _resourceRows(writer, resource),
          hasLength(1),
          reason: 'startup should register $resource',
        );
      });

      test('discovery advertises the MCP resource at the origin', () async {
        final metadata = await getMetadata(
          _protectedResource,
          serverUri: serverUri,
        );
        expect(metadata['resource'], resource);
        expect(metadata['authorization_servers'], [origin]);
        expect(metadata['scopes_supported'], unorderedEquals(_defaultScopes));
      });
    });
  }

  group('OAuth discovery with the agent API enabled', () {
    late Connection writer;
    late String origin;

    Future<void> registerResource(String path, List<String> scopes) async {
      await writer.execute(
        Sql.named('''
INSERT INTO public.oauth_resource (uri, scopes) VALUES (@uri, @scopes)
ON CONFLICT (uri) DO UPDATE SET scopes = EXCLUDED.scopes
'''),
        parameters: {
          'uri': '$origin$path',
          'scopes': TypedValue(Type.textArray, scopes),
        },
      );
    }

    setUpAll(() async {
      writer = await setUpAgentClientDatabase(enabledTarget);
      origin = getIt<Env>().serverUri.origin;
      await registerResource('/mcp', _customScopes);
      await registerResource(_secondResourcePath, ['calendar.read']);
      handler = (await getIt.getAsync<RootRouter>()).routeHandler();
    });

    test(
      'authorization server advertises its issuer, endpoints, and OAuth capabilities',
      () async {
        final metadata = await getMetadata(_authorizationServer);
        expect(metadata, containsPair('issuer', origin));
        expect(
          metadata,
          containsPair('response_types_supported', ['code']),
        );
        expect(
          metadata,
          containsPair('code_challenge_methods_supported', ['S256']),
        );
        expect(
          metadata,
          containsPair('client_id_metadata_document_supported', true),
        );
        expect(
          metadata,
          containsPair('token_endpoint_auth_methods_supported', ['none']),
        );
        expect(
          metadata['grant_types_supported'],
          unorderedEquals(['authorization_code', 'refresh_token']),
        );
        expect(
          metadata,
          containsPair('authorization_response_iss_parameter_supported', true),
        );
        for (final endpoint in _endpointPaths.entries) {
          expect(
            metadata,
            containsPair(endpoint.key, '$origin${endpoint.value}'),
          );
        }
      },
    );

    for (final path in [_protectedResource, '$_protectedResource/mcp']) {
      test(
        'GET $path publishes the registered MCP resource and scopes',
        () async {
          final metadata = await getMetadata(path);
          final authorizationServer = await getMetadata(_authorizationServer);
          expect(metadata['resource'], '$origin/mcp');
          expect(metadata['authorization_servers'], [
            authorizationServer['issuer'],
          ]);
          expect(
            metadata['scopes_supported'],
            unorderedEquals(_customScopes),
          );
          final rows = await _resourceRows(writer, '$origin/mcp');
          expect(rows, hasLength(1));
          expect(rows.single[1], unorderedEquals(_customScopes));
        },
      );
    }

    test(
      'a second registered resource publishes its own scopes and the same issuer',
      () async {
        final unregistered = await send('GET', '$_protectedResource/other');
        expect(unregistered.statusCode, 404);

        final metadata = await getMetadata(
          '$_protectedResource$_secondResourcePath',
        );
        expect(metadata['resource'], '$origin$_secondResourcePath');
        expect(metadata['authorization_servers'], [origin]);
        expect(metadata['scopes_supported'], ['calendar.read']);
      },
    );
  });

  for (final (label, flag) in [('disabled', false), ('unset', null)]) {
    group('Agent API flag $label', () {
      setUpAll(() async {
        await setUpAgentClientDatabase(_target(label), agentApiEnabled: flag);
        handler = (await getIt.getAsync<RootRouter>()).routeHandler();
      });

      test(
        'agent routes return 404 and the health probe stays available',
        () async {
          for (final (method, path) in [
            ('POST', '/mcp'),
            ('POST', '/oauth/token'),
            ('POST', '/oauth/register'),
            ('POST', '/oauth/revoke'),
            ('GET', '/oauth/authorize'),
            ('GET', _authorizationServer),
            ('GET', _protectedResource),
            ('GET', '$_protectedResource/mcp'),
          ]) {
            final response = await send(method, path);
            expect(response.statusCode, 404, reason: '$method $path');
          }

          final health = await send('GET', '/health');
          expect(health.statusCode, 200);
          expect(
            jsonDecode(await health.readAsString()),
            containsPair('status', 'ok'),
          );
        },
      );
    });
  }
}
