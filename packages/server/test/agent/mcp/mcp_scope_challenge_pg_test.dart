@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'mcp_pg_fixture.dart';

Future<void> main() {
  const scopes = ['people.write', 'trust.write'];
  final method = McpTestMethod('test/scoped-operation', requiredScopes: scopes);

  return McpPgFixture.register(
    'scope',
    (fixture) {
      test('challenges for every required scope before dispatch', () async {
        final harness = fixture();
        final limited = await harness.issue(scopes: ['people.write']);
        final denied = await harness.probe.post(
          method.name,
          token: limited.access,
          revision: '2025-11-25',
        );
        expect(denied.statusCode, 403);
        final challenge = denied.headers['www-authenticate'] ?? '';
        final bearer = RegExp(r'^Bearer\s+', caseSensitive: false);
        expect(challenge, matches(bearer));
        final parameters = challenge.replaceFirst(bearer, '');
        expect(
          parameters,
          matches(
            RegExp(
              r'(?:^|,)\s*error\s*=\s*(?:"insufficient_scope"|insufficient_scope)\s*(?=,|$)',
            ),
          ),
        );
        final scopeValue = RegExp(
          r'(?:^|,)\s*scope\s*=\s*"([^"]*)"',
        ).firstMatch(parameters)?.group(1);
        expect(scopeValue?.split(' '), unorderedEquals(scopes));
        requireNoRpcResult(denied);
        expect(method.invocations, 0);

        await harness.oauth.query('DELETE FROM public.oauth_authorize_tx');
        final permitted = await harness.issue(scopes: scopes);
        final allowed = await harness.probe.post(
          method.name,
          token: permitted.access,
          revision: '2025-11-25',
        );
        expect(requireResult(allowed), containsPair('performed', true));
      });
    },
    requestContext: method.requestContext,
  );
}
