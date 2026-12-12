@Tags(['pg'])
library;

import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/env.dart';

import '../agent/client/agent_client_pg_fixture.dart';
import '../support/disposable_pg_target.dart';

const _inspectorOrigin = 'http://localhost:6274';
const _authorizationServer = '/.well-known/oauth-authorization-server';
const _protectedResource = '/.well-known/oauth-protected-resource';
const _graphql = '/api/v2/graphql';
const _allowOrigin = 'access-control-allow-origin';
const _allowHeaders = 'access-control-allow-headers';
const _allowCredentials = 'access-control-allow-credentials';
const _exposeHeaders = 'access-control-expose-headers';

const _requestedHeaders = [
  'Authorization',
  'Content-Type',
  'Mcp-Protocol-Version',
  'Mcp-Method',
  'Mcp-Name',
  'Mcp-Session-Id',
];

Iterable<String> _headerTokens(Response response, String name) =>
    (response.headers[name] ?? '')
        .split(',')
        .map(
          (token) => token.trim().toLowerCase(),
        );

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_AGENT_CORS_TEST_DB',
    defaultNamePrefix: 'tentura_test_agent_cors',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late Handler handler;
  late String serverOrigin;

  setUpAll(() async {
    await setUpAgentClientDatabase(target);
    serverOrigin = getIt<Env>().serverUri.origin;
    handler = (await getIt.getAsync<RootRouter>()).routeHandler();
  });

  Future<Response> send(
    String method,
    String path, {
    String origin = _inspectorOrigin,
    String? requestedMethod,
    List<String> requestedHeaders = _requestedHeaders,
  }) async => handler(
    Request(
      method,
      agentClientTestOrigin.resolve(path),
      headers: {
        'origin': origin,
        if (requestedMethod != null) ...{
          'access-control-request-method': requestedMethod,
          'access-control-request-headers': requestedHeaders.join(', '),
        },
      },
    ),
  );

  group('Cross-origin OAuth discovery and MCP', () {
    for (final (method, path) in [
      ('GET', _authorizationServer),
      ('GET', _protectedResource),
      ('GET', '$_protectedResource/mcp'),
      ('POST', '/oauth/token'),
      ('POST', '/oauth/register'),
      ('POST', '/oauth/revoke'),
      ('POST', '/mcp'),
    ]) {
      test(
        'preflight to $path permits the browser client and its request headers',
        () async {
          final response = await send('OPTIONS', path, requestedMethod: method);
          expect(response.statusCode, inInclusiveRange(200, 299));
          expect(response.headers[_allowOrigin], anyOf('*', _inspectorOrigin));
          expect(
            _headerTokens(response, _allowHeaders),
            containsAll(_requestedHeaders.map((name) => name.toLowerCase())),
          );
          expect(
            response.headers[_allowCredentials]?.toLowerCase(),
            isNot('true'),
          );
          if (path == '/mcp') {
            expect(
              _headerTokens(response, _exposeHeaders),
              contains('www-authenticate'),
            );
          }
        },
      );
    }

    for (final origin in [_inspectorOrigin, 'https://oauth-client.example']) {
      test(
        'authorization metadata exposes WWW-Authenticate to $origin',
        () async {
          final response = await send(
            'GET',
            _authorizationServer,
            origin: origin,
          );
          expect(
            _headerTokens(response, _exposeHeaders),
            contains('www-authenticate'),
          );
          expect(response.statusCode, 200);
          expect(response.headers[_allowOrigin], anyOf('*', origin));
          expect(
            response.headers[_allowCredentials]?.toLowerCase(),
            isNot('true'),
          );
        },
      );
    }
  });

  group('OAuth consent navigation', () {
    for (final method in ['GET', 'OPTIONS']) {
      test(
        '$method /oauth/authorize emits no CORS allow-origin header',
        () async {
          final response = await send(
            method,
            '/oauth/authorize',
            requestedMethod: method == 'OPTIONS' ? 'GET' : null,
          );
          expect(response.headers, isNot(contains(_allowOrigin)));
        },
      );
    }
  });

  test('GraphQL keeps its existing same-origin preflight policy', () async {
    const graphqlHeaders =
        'sentry-trace, baggage, content-type, authorization, '
        'X-Hasura-Query-Context, accept, user-agent';
    final foreign = await send('OPTIONS', _graphql, requestedMethod: 'POST');
    expect(foreign.headers[_allowOrigin], isNot(anyOf(_inspectorOrigin, '*')));

    final same = await send(
      'OPTIONS',
      _graphql,
      origin: serverOrigin,
      requestedMethod: 'POST',
      requestedHeaders: graphqlHeaders.split(', '),
    );
    expect(same.statusCode, inInclusiveRange(200, 299));
    expect(same.headers[_allowOrigin], serverOrigin);
    expect(same.headers[_allowCredentials], 'false');
    expect(same.headers[_allowHeaders], graphqlHeaders);
  });
}
