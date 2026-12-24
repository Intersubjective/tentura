@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/field_arrange_pg_fixture.dart';
import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../trust/mcp_trust_pg_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart' show legacySchemaSnapshot;
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

Future<void> main() {
  const scopes = ['people.write', 'trust.write'];
  final method = McpTestMethod('test/scoped-operation', requiredScopes: scopes);

  return McpPgFixture.register(
    'scope',
    (fixture) {
      group('Trust tool scope challenges', () {
        for (final tool in trustTools) {
          test(
            '$tool requires trust.write without changing trust state',
            () async {
              final harness = fixture();
              final accounts = PeopleReadPgFixture(harness);
              final owner = await accounts.createUser('Garden owner');
              final people = TrustPeoplePgFixture(harness, owner);
              final target = await people.createPerson();
              await people.prepareTargets(tool, [target]);
              final before = await people.snapshot();
              final token = await accounts.token(
                owner,
                scopes: ['tentura.read', 'people.write'],
              );

              final denied = await harness.probe.post(
                'tools/call',
                token: token,
                revision: '2025-11-25',
                params: {
                  'name': tool,
                  'arguments': {
                    'person_id': target,
                    'operation_id': 'trust-write',
                  },
                },
              );
              expect(denied.statusCode, 403, reason: denied.body);
              final challenge = denied.headers['www-authenticate'];
              expect(challenge, startsWith('Bearer '));
              expect(challenge, contains('error="insufficient_scope"'));
              expect(challenge, contains('scope="trust.write"'));
              requireNoRpcResult(denied);
              expect(await people.snapshot(), before);
            },
          );
        }
      });

      group('Field pin tool scope challenges', () {
        for (final tool in ['tentura_field_pin', 'tentura_field_unpin']) {
          test('$tool requires field.write without changing anchors', () async {
            final harness = fixture();
            final field = FieldArrangeFixture();
            await field.reset(harness);
            final person = await field.peer();
            await field.pin({person: (x: 4, y: -7)});
            final token = await field.people.token(
              field.owner,
              scopes: ['tentura.read', 'people.write'],
            );
            final before = await field.rows('constellation_anchor');
            expect(before, hasLength(1));
            final denied = await callPeopleReadTool(harness, token, tool, {
              'ids': [person],
            });

            expect(denied.statusCode, 403, reason: denied.body);
            final challenge = denied.headers['www-authenticate'];
            expect(challenge, startsWith('Bearer '));
            expect(challenge, contains('error="insufficient_scope"'));
            expect(challenge, contains('scope="field.write"'));
            requireNoRpcResult(denied);
            expect(await field.rows('constellation_anchor'), before);
          });
        }
      });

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

      group('People reachability and batch context access', () {
        for (final (name, required) in [
          ('tentura_person_explain_reachability', 'person_id'),
          ('tentura_people_context', 'person_ids'),
        ]) {
          test(
            'tentura.read advertises $name as a read-only people read',
            () async {
              final harness = fixture();
              final token = (await harness.issue(
                scopes: ['tentura.read'],
              )).access;
              final probe = createMcpProbe(
                harness.oauth.api,
                Uri.parse(harness.oauth.origin),
                requestContext: const {},
              );
              final tools = listedMcpTools(await listMcpTools(probe, token));
              final matches = tools.where((tool) => tool['name'] == name);
              expect(
                matches,
                hasLength(1),
                reason: 'Missing $name for tentura.read',
              );
              final tool = matches.single;
              expect(tool['kind'], 'read', reason: name);
              expect(tool['scopes'], ['tentura.read'], reason: name);
              expect(
                tool['annotations'],
                allOf(
                  containsPair('readOnlyHint', true),
                  containsPair('openWorldHint', false),
                  containsPair('destructiveHint', false),
                ),
              );
              expect(
                tool['securitySchemes'],
                contains(
                  allOf(
                    containsPair('type', 'oauth2'),
                    containsPair('scopes', ['tentura.read']),
                  ),
                ),
              );
              final input = tool['inputSchema']! as JsonObject;
              expect(input['required'], contains(required));
              expect(
                (input['properties']! as JsonObject)[required],
                isA<JsonObject>(),
              );
              expect(tool['outputSchema'], isA<JsonObject>());
            },
          );
        }

        for (final (tool, args) in [
          (
            'tentura_person_explain_reachability',
            (String person) => <String, Object?>{'person_id': person},
          ),
          (
            'tentura_people_context',
            (String person) => <String, Object?>{
              'person_ids': [person],
            },
          ),
        ]) {
          test(
            '$tool is listed for tentura.read and challenges a grant without it',
            () async {
              final harness = fixture();
              final data = PeopleReadPgFixture(harness);
              final owner = await data.createUser('Garden owner');
              final person = await data.createUser('Anna K.');
              await data.voteFor(owner, person);
              final full = await data.token(owner);
              // Independent consents in one test reuse the fixture OAuth state.
              await harness.oauth.query(
                'DELETE FROM public.oauth_authorize_tx',
              );
              final token = await data.token(owner, scopes: ['people.write']);
              expect(
                listedMcpToolNames(await listMcpTools(harness.probe, full)),
                contains(tool),
              );
              expect(
                listedMcpToolNames(await listMcpTools(harness.probe, token)),
                isNot(contains(tool)),
              );
              final denied = await callPeopleReadTool(
                harness,
                token,
                tool,
                args(person),
              );
              expectMcpScopeDenial(denied, 'scope="tentura.read"');
              requireNoRpcResult(denied);
            },
          );

          test('$tool is refused once the grant is revoked', () async {
            final harness = fixture();
            final data = PeopleReadPgFixture(harness);
            final owner = await data.createUser('Garden owner');
            final person = await data.createUser('Anna K.');
            await data.voteFor(owner, person);
            final token = await data.token(owner);
            final allowed = requireResult(
              await callPeopleReadTool(harness, token, tool, args(person)),
            );
            expect(allowed['isError'], isNot(true), reason: '$allowed');
            await harness.oauth.query(
              'UPDATE public.agent_grant SET revoked_at = clock_timestamp() '
              'WHERE user_id = @owner AND revoked_at IS NULL',
              {'owner': owner},
            );
            expectMcpUnauthenticated(
              await callPeopleReadTool(harness, token, tool, args(person)),
            );
          });
        }
      });

      group('Request read scope challenges', () {
        test(
          'Request state is hidden and challenges grants without tentura.read',
          () async {
            const tool = 'tentura_request_state';
            final harness = fixture();
            final people = PeopleReadPgFixture(harness);
            final author = await people.createUser('Garden organizer');
            final id = await people.createRequest(author, 'Plant new trees');
            final token = await people.token(author, scopes: ['people.write']);
            expect(
              listedMcpToolNames(await listMcpTools(harness.probe, token)),
              isNot(contains(tool)),
            );
            final denied = await callPeopleReadTool(harness, token, tool, {
              'request_id': id,
            });
            expectMcpScopeDenial(denied, 'scope="tentura.read"');
            requireNoRpcResult(denied);
          },
        );

        test(
          'Request search (tentura_request_search) is hidden and challenges '
          'grants without tentura.read',
          () async {
            const tool = 'tentura_request_search';
            final harness = fixture();
            final people = PeopleReadPgFixture(harness);
            final author = await people.createUser('Garden organizer');
            await people.createRequest(author, 'Plant new trees');
            final token = await people.token(author, scopes: ['people.write']);
            // Independent consents in one test reuse the fixture OAuth state.
            await harness.oauth.query('DELETE FROM public.oauth_authorize_tx');
            final full = await people.token(author);
            expect(
              listedMcpToolNames(await listMcpTools(harness.probe, full)),
              contains(tool),
            );
            expect(
              listedMcpToolNames(await listMcpTools(harness.probe, token)),
              isNot(contains(tool)),
            );
            final denied = await callPeopleReadTool(harness, token, tool, {
              'query': 'trees',
            });
            expectMcpScopeDenial(denied, 'scope="tentura.read"');
            requireNoRpcResult(denied);
            // The same denial the Request list gives this token.
            final listed = await callPeopleReadTool(
              harness,
              token,
              'tentura_requests_list',
              {},
            );
            expectMcpScopeDenial(listed, 'scope="tentura.read"');
            expect(denied.statusCode, listed.statusCode);
            expect(
              denied.headers['www-authenticate'],
              listed.headers['www-authenticate'],
            );
            expect(_withoutRpcId(denied.body), _withoutRpcId(listed.body));
          },
        );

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

      group('A grant with one scope', () {
        for (final grant in authorizeScopes) {
          test('$grant is refused every other kind of production tool, '
              'without effect', () async {
            final harness = fixture();
            // The normal registry; this suite's own probe adds a test method.
            final probe = createMcpProbe(
              harness.oauth.api,
              Uri.parse(harness.oauth.origin),
              requestContext: const {},
            );
            final calls =
                (jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                        as JsonObject)['tools']!
                    as JsonObject;
            // One tool for each combination of scopes and kind the grant
            // lacks, called with arguments the tool accepts.
            final outside = <String, String>{};
            for (final MapEntry(key: tool, value: action) in actionDescriptors(
              readInventory(),
            ).entries) {
              final scopes = names(action, 'scopes');
              if (scopes.any((scope) => scope != grant)) {
                outside.putIfAbsent('$scopes ${action['kind']}', () => tool);
              }
            }
            expect(outside, hasLength(greaterThan(8)));
            final token = (await harness.issue(scopes: [grant])).access;
            final listed = listedMcpToolNames(await listMcpTools(probe, token));
            final before = await _publicData(harness);
            for (final tool in outside.values) {
              expect(listed, isNot(contains(tool)));
              final arguments =
                  ((calls[tool]! as JsonObject)['legacyCalls']!
                          as List<Object?>)
                      .first;
              final denied = await probe.post(
                'tools/call',
                token: token,
                revision: '2025-11-25',
                params: {'name': tool, 'arguments': arguments},
              );
              expect(denied.statusCode, 403, reason: '$tool: ${denied.body}');
              final missing = names(
                actionDescriptors(readInventory())[tool]!,
                'scopes',
              ).where((scope) => scope != grant);
              for (final scope in missing) {
                expectMcpScopeDenial(denied, scope);
              }
            }
            expect(await _publicData(harness), before);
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

/// A response body with its per-call JSON-RPC id removed, for comparing two
/// denials of different calls.
Object? _withoutRpcId(String body) {
  try {
    final decoded = jsonDecode(body);
    return decoded is Map<String, Object?>
        ? ({...decoded}..remove('id'))
        : decoded;
  } on FormatException {
    return body;
  }
}

/// A digest of the rows of every public table, except the grant's own usage
/// record and call-rate counter.
Future<Map<String, String>> _publicData(McpPgFixture harness) async => {
  for (final row in await harness.oauth.query('''
SELECT c.relname::text, md5(query_to_xml(
         format('SELECT * FROM public.%I t ORDER BY t::text', c.relname),
         true, false, '')::text)
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind = 'r'
  AND c.relname NOT IN ('agent_grant', 'agent_call_window')
'''))
    row[0]! as String: row[1]! as String,
};
