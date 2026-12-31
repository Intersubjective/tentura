import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/pg_test_public_keys.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';

const grantOwner = 'U15d538793de7';
const readScope = 'tentura.read';
const trustScope = 'trust.write';
const listGrants = '''
{
  myAgentGrants {
    id clientName verified scopes version
    policy { confirmMode admissionMode dailyOutwardBudget }
    createdAt lastUsedAt revoked revokedAt
  }
}
''';

String updateGrant(
  String id,
  List<String> scopes, {
  required Object? version,
  AgentConfirmMode confirmMode = AgentConfirmMode.negativeOnly,
  AgentAdmissionMode admissionMode = AgentAdmissionMode.any,
  int? budget = 200,
}) =>
    '''
mutation {
  agentGrantUpdate(
    id: ${jsonEncode(id)}
    scopes: ${jsonEncode(scopes)}
    ${version == null ? '' : 'version: ${jsonEncode(version)}'}
    policy: {
      confirmMode: ${jsonEncode(confirmMode.value)}
      admissionMode: ${jsonEncode(admissionMode.value)}
      dailyOutwardBudget: ${budget ?? 'null'}
    }
  )
}
''';

String revokeGrant(String id) =>
    'mutation { agentGrantRevoke(id: ${jsonEncode(id)}) }';

Future<void> registerGrantTests(
  String name,
  void Function(McpPgFixture Function()) tests, {
  Map<String, Object> requestContext = const {},
  int connections = 1,
  String? lastInclusiveVersion,
  String? contactMatchHmacKeys,
}) => McpPgFixture.register(
  name,
  (fixture) {
    setUp(() async {
      await fixture().oauth.query(
        'INSERT INTO public."user" (id, display_name, public_key) '
        'VALUES (@id, @id, @key) ON CONFLICT (id) DO NOTHING',
        {'id': grantOwner, 'key': pgTestPublicKey('grantowner', 1)},
      );
    });
    tests(fixture);
  },
  requestContext: requestContext,
  connections: connections,
  lastInclusiveVersion: lastInclusiveVersion,
  contactMatchHmacKeys: contactMatchHmacKeys,
);

extension AgentGrantsPgFixture on McpPgFixture {
  Future<String> approveGrant({required List<String> scopes}) async =>
      oauth.approveCode(
        scopes: scopes,
        browserSession: await oauth.session(user: grantOwner),
      );

  Future<IssuedTokens> issueGrant({required List<String> scopes}) async =>
      expectIssuedTokens(
        await oauth.redeem(await approveGrant(scopes: scopes)),
      );

  Future<String> createUser() async {
    final id = generateId('U');
    await oauth.query(
      'INSERT INTO public."user" (id, display_name, public_key) '
      'VALUES (@id, @id, @key)',
      {'id': id, 'key': tokenHash(id).substring(0, 44)},
    );
    return id;
  }

  Future<String> humanJwt({String user = grantOwner}) async {
    final browser = await oauth.session(user: user);
    final response = await probe.client.post(
      probe.baseUrl.resolve('/api/v2/session/access-token'),
      headers: {'cookie': browser.cookie},
    );
    expect(response.statusCode, 200, reason: response.body);
    final body = jsonDecode(response.body) as Map<String, Object?>;
    expect(
      body['access_token'],
      isA<String>().having((v) => v, 'JWT', isNotEmpty),
    );
    final jwt = body['access_token']! as String;
    expect(await graphqlBody(jwt, '{ __typename }'), {
      'data': {'__typename': 'Query'},
    });
    return jwt;
  }

  Future<Response> graphql(String bearer, String document) async => oauth.api(
    Request(
      'POST',
      probe.baseUrl.resolve('/api/v2/graphql'),
      headers: {
        'authorization': 'Bearer $bearer',
        'content-type': 'application/json',
      },
      body: jsonEncode({'query': document}),
    ),
  );

  Future<Map<String, Object?>> graphqlBody(
    String bearer,
    String document,
  ) async {
    final response = await graphql(bearer, document);
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return jsonDecode(body) as Map<String, Object?>;
  }

  Future<Object?> graphqlSuccess(
    String bearer,
    String document,
    String field,
  ) async {
    final body = await graphqlBody(bearer, document);
    expect(body['errors'], isNull, reason: '$field must succeed: $body');
    expect(body['data'], isA<Map<String, Object?>>());
    final data = body['data']! as Map<String, Object?>;
    expect(data, contains(field));
    return data[field];
  }

  Future<void> expectMutationSuccess(
    String bearer,
    String document,
    String field,
  ) async {
    expect(await graphqlSuccess(bearer, document, field), isTrue);
  }

  Future<void> expectMutationRefused(String bearer, String document) async {
    final body = await graphqlBody(bearer, document);
    expectMutationRefusedBody(body);
  }

  Future<List<Map<String, Object?>>> grants(String bearer) async {
    final result = await graphqlSuccess(bearer, listGrants, 'myAgentGrants');
    expect(result, isA<List<Object?>>());
    return (result! as List<Object?>).cast<Map<String, Object?>>();
  }

  Future<Map<String, Object?>> grantFor(String bearer, String id) async =>
      (await grants(bearer)).singleWhere((grant) => grant['id'] == id);

  Future<Object> grantVersion(String bearer, String id) async =>
      versionOf(await grantFor(bearer, id));

  Future<String> grantId(IssuedTokens tokens) async {
    final active = await oauth.lookupAccess(tokens.access);
    expect(
      active,
      isNotNull,
      reason: 'The fixture must issue a live access token',
    );
    return active!.grant.consent.id;
  }

  Future<String> storedGrant(String id) async {
    final rows = await oauth.query(
      'SELECT to_jsonb(g)::text FROM public.agent_grant AS g WHERE id = @id::uuid',
      {'id': id},
    );
    expect(rows, hasLength(1));
    return rows.single.single! as String;
  }

  Future<String> seedGrant({
    String user = grantOwner,
    String? clientId,
    List<String> scopes = const [readScope],
    Map<String, Object?> policy = const {
      'confirm_mode': 'negative_only',
      'admission_mode': 'any',
      'daily_outward_budget': 200,
    },
    DateTime? lastUsedAt,
  }) async {
    final result = await oauth.query(
      '''
INSERT INTO public.agent_grant
  (user_id, client_id, resource, scopes, policy, label, terms_version, created_at, last_used_at)
VALUES
  (@user, @client, @resource, @scopes, @policy::jsonb,
   'Consent label', 'test-terms', '2026-01-02T03:04:05Z', @lastUsedAt)
RETURNING id::text
''',
      {
        'user': user,
        'client': clientId ?? oauth.clientId,
        'resource': oauth.resource,
        'scopes': TypedValue(Type.textArray, scopes),
        'policy': jsonEncode(policy),
        'lastUsedAt': TypedValue(Type.timestampTz, lastUsedAt),
      },
    );
    return result.single.single! as String;
  }

  Future<Response> refresh(String token) async => oauth.api(
    Request(
      'POST',
      probe.baseUrl.resolve('/oauth/token'),
      headers: const {'content-type': 'application/x-www-form-urlencoded'},
      body: Uri(
        queryParameters: {
          'grant_type': 'refresh_token',
          'refresh_token': token,
          'client_id': oauth.clientId,
          'resource': oauth.resource,
        },
      ).query,
    ),
  );

  Future<DateTime> databaseTime() async =>
      (await oauth.query('SELECT clock_timestamp()')).single.single!
          as DateTime;
}

DateTime grantTimestamp(Object? value) {
  expect(value, isA<String>(), reason: 'Grant timestamps must be serialized');
  return DateTime.parse(value! as String).toUtc();
}

Object versionOf(Map<String, Object?> grant) {
  expect(
    grant['version'],
    isNotNull,
    reason: 'Missing version for ${grant['id']}',
  );
  return grant['version']!;
}

void expectMutationRefusedBody(Map<String, Object?> body) {
  expect(
    body['errors'],
    isA<List<Object?>>().having((v) => v, 'errors', isNotEmpty),
    reason: '$body',
  );
  expect(body['data'], isNull, reason: '$body');
}
