@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import '../mcp/mcp_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('dev_auth', (fixture) {
  final devToken = newTokenFixtureValue();
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start(token: devToken);
  });

  test(
    'the developer bearer is accepted only at the developer endpoint',
    () async {
      // Use the same length and alphabet as a real OAuth access token so the
      // public endpoint cannot reject it just for failing its syntax check.
      await router.production.expectUnauthorized(
        await router.production.sendInitialize(devToken),
      );
      expectDevMcpInitialized(await router.initialize(token: devToken));
    },
  );

  test(
    'a live MCP OAuth access token cannot authorize developer MCP',
    () async {
      final token = (await fixture().issue()).access;
      expect(
        requireResult(await router.production.sendInitialize(token)),
        containsPair('protocolVersion', legacyRevision),
      );
      final response = await router.initialize(token: token);
      expect(response.statusCode, 401, reason: response.body);
    },
  );

  test('a live app JWT cannot authorize developer MCP', () async {
    final oauth = fixture().oauth;
    final user = await DevPuppetPgFixture(oauth.writer).createUser();
    final browser = await oauth.session(user: user);
    final sessionResponse = await router.client.post(
      router.url.resolve('/api/v2/session/access-token'),
      headers: {'cookie': browser.cookie},
    );
    expect(sessionResponse.statusCode, 200, reason: sessionResponse.body);
    final jwt = requireJsonMap(
      jsonDecode(sessionResponse.body),
    )['access_token'];
    expect(jwt, isA<String>());
    final profile = await router.client.get(
      router.url.resolve('/api/v2/accounts/me/profile'),
      headers: {'authorization': 'Bearer $jwt'},
    );
    expect(profile.statusCode, 200, reason: profile.body);
    final response = await router.initialize(token: jwt! as String);
    expect(response.statusCode, 401, reason: response.body);
  });

  for (final (label, token, query) in [
    ('no Authorization header', null, null),
    (
      'a bearer with the last character changed',
      '${devToken.substring(0, devToken.length - 1)}'
          '${devToken.endsWith('x') ? 'y' : 'x'}',
      null,
    ),
    ('the correct bearer only in the query', null, {'token': devToken}),
  ]) {
    test('developer MCP returns 401 for $label', () async {
      final response = await router.initialize(token: token, query: query);
      expect(response.statusCode, 401, reason: response.body);
    });
  }
});
