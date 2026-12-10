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

Future<void> main() async {
  final enabledTarget = _target('on');
  final skip = await pgSkipReason(enabledTarget);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late Handler handler;

  Future<Response> send(String method, String path) async => handler(
    Request(method, agentClientTestOrigin.resolve(path)),
  );

  Future<Map<String, Object?>> getMetadata(String path) async {
    final response = await send('GET', path);
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: 'GET $path returned $body');
    expect(
      response.headers['content-type']?.split(';').first.trim(),
      'application/json',
      reason: path,
    );
    final metadata = jsonDecode(body);
    expect(metadata, isA<Map<String, Object?>>());
    return metadata as Map<String, Object?>;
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
      await registerResource('/mcp', ['tentura.read', 'discussions.read']);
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
            unorderedEquals(['tentura.read', 'discussions.read']),
          );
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
