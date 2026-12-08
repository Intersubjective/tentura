@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

Future<void> main() {
  const scopes = ['people.write', 'trust.write'];
  final method = McpTestMethod('test/scoped-operation', requiredScopes: scopes);

  return McpPgFixture.register(
    'scope',
    (fixture) {
      group('People and Field tool scope challenges', () {
        for (final tool in peopleReadTools) {
          test('$tool challenges a grant without tentura.read', () async {
            final harness = fixture();
            final data = PeopleReadPgFixture(harness);
            final owner = await data.createUser('Garden owner');
            final person = await data.createPhantom(owner, 'Anna K.');
            final token = await data.token(owner, scopes: ['people.write']);
            final denied = await callPeopleReadTool(harness, token, tool, {
              if (tool == personGetTool) 'person_id': person,
            });

            expect(denied.statusCode, 403, reason: denied.body);
            final challenge = denied.headers['www-authenticate'];
            expect(challenge, startsWith('Bearer '));
            expect(challenge, contains('error="insufficient_scope"'));
            expect(challenge, contains('scope="tentura.read"'));
            requireNoRpcResult(denied);
          });
        }
      });

      group('Request read scope challenges', () {
        for (final (label, tool) in [
          ('Request list', 'tentura_requests_list'),
          ('Request detail', 'tentura_request_get'),
        ]) {
          test('$label challenges a grant without tentura.read', () async {
            final harness = fixture();
            final data = PeopleReadPgFixture(harness);
            final author = await data.createUser('Garden organizer');
            final request = await data.createRequest(author, 'Plant new trees');
            final token = await data.token(author, scopes: ['people.write']);
            final denied = await callPeopleReadTool(harness, token, tool, {
              if (tool == 'tentura_request_get') 'request_id': request,
            });

            expect(denied.statusCode, 403, reason: denied.body);
            final challenge = denied.headers['www-authenticate'];
            expect(challenge, startsWith('Bearer '));
            expect(challenge, contains('error="insufficient_scope"'));
            expect(challenge, contains('scope="tentura.read"'));
            requireNoRpcResult(denied);
          });
        }
      });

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
