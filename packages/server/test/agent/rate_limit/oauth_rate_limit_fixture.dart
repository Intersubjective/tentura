import 'dart:convert';

import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import '../../support/shelf_test_peer.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../client/agent_client_pg_fixture.dart';

const rateLimitPeer = '203.0.113.9';

Future<Response> registerClient(
  Handler api, {
  String peer = rateLimitPeer,
  String? forwardedFor,
}) async => api(
  Request(
    'POST',
    agentClientTestOrigin.resolve('/oauth/register'),
    headers: {
      'content-type': 'application/json',
      'x-forwarded-for': ?forwardedFor,
    },
    context: shelfTestPeer(peer),
    body: jsonEncode({
      'client_name': 'Garden',
      'redirect_uris': [authorizeRedirect],
      'token_endpoint_auth_method': 'none',
    }),
  ),
);

Future<Response> authorizeFromPeer(
  OAuthAuthorizeFixture fixture, {
  String? clientId,
}) async => fixture.api(
  Request(
    'GET',
    agentClientTestOrigin
        .resolve('/oauth/authorize')
        .replace(
          queryParameters: {
            'response_type': 'code',
            'client_id': clientId ?? fixture.clientId,
            'redirect_uri': authorizeRedirect,
            'code_challenge': authorizeChallenge,
            'code_challenge_method': 'S256',
            'resource': fixture.resource,
            'scope': 'tentura.read',
          },
        ),
    context: shelfTestPeer(rateLimitPeer),
  ),
);

Future<void> expectRateLimited(Response response) async {
  expect(response.statusCode, 429);
  final retryAfter = response.headers['retry-after'];
  expect(retryAfter, matches(r'^\d+$'));
  expect(int.parse(retryAfter!), greaterThan(0));
}
