import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/port/agent_auth_repository_port.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../client/agent_client_pg_fixture.dart';

const tokenScopes = ['tentura.read', 'people.write'];
const _verifier = 'a-public-client-test-verifier-with-43-characters';

typedef IssuedTokens = ({String access, String refresh});

Future<OAuthAuthorizeFixture> startTokenFixture(
  DisposablePgTarget target, {
  String? lastInclusiveVersion,
  int maxConnectionCount = 1,
  String? contactMatchHmacKeys,
}) => OAuthAuthorizeFixture.start(
  target,
  setUpDatabase: (target) => setUpAgentClientDatabase(
    target,
    lastInclusiveVersion: lastInclusiveVersion,
    maxConnectionCount: maxConnectionCount,
    oauthPreloadEnabled: false,
    contactMatchHmacKeys: contactMatchHmacKeys,
  ),
);

String tokenHash(String token) => sha256.convert(utf8.encode(token)).toString();

String newTokenFixtureValue() {
  final random = Random.secure();
  return base64Url
      .encode(List.generate(32, (_) => random.nextInt(256)))
      .replaceAll('=', '');
}

extension OAuthTokenFixture on OAuthAuthorizeFixture {
  Future<String> approveCode({
    String? audience,
    List<String> scopes = tokenScopes,
    BrowserSession? browserSession,
    Map<String, String?> authorizeOverrides = const {},
  }) async {
    final browser = browserSession ?? await session();
    final page = await authorize(
      session: browser,
      overrides: {
        'resource': audience ?? resource,
        'scope': scopes.join(' '),
        ...authorizeOverrides,
      },
    );
    final csrf = await expectConsentToken(page);
    final tx = await query(
      'SELECT id::text FROM public.oauth_authorize_tx WHERE state = @state',
      {'state': authorizeState},
    );
    final response = await decide(
      tx: tx.single.single! as String,
      session: browser,
      csrf: csrf,
      scopes: scopes,
      originHeader: origin,
    );
    expect(
      response.statusCode,
      302,
      reason: 'Consent must issue a code: ${await response.readAsString()}',
    );
    final code = Uri.parse(
      response.headers['location']!,
    ).queryParameters['code'];
    expect(code, isNotEmpty, reason: 'Consent redirect must include a code');
    return code!;
  }

  Future<Response> redeem(
    String code, {
    Map<String, String?> overrides = const {},
  }) => postToken({
    'grant_type': 'authorization_code',
    'code': code,
    'client_id': clientId,
    'redirect_uri': authorizeRedirect,
    'code_verifier': _verifier,
    'resource': resource,
    ...overrides,
  });

  Future<Response> postToken(Map<String, String?> fields) => _postForm(
    '/oauth/token',
    {
      for (final entry in fields.entries)
        if (entry.value != null) entry.key: entry.value!,
    },
  );

  Future<Response> revoke(String token) => _postForm('/oauth/revoke', {
    'client_id': clientId,
    'token': token,
  });

  Future<Response> _postForm(String path, Map<String, String> fields) async =>
      api(
        Request(
          'POST',
          agentClientTestOrigin.resolve(path),
          headers: const {'content-type': 'application/x-www-form-urlencoded'},
          body: Uri(queryParameters: fields).query,
        ),
      );

  Future<String> registerOtherClient() async {
    final response = await api(
      Request(
        'POST',
        agentClientTestOrigin.resolve('/oauth/register'),
        headers: const {'content-type': 'application/json'},
        body: jsonEncode({
          'client_name': 'Another public client',
          'redirect_uris': [authorizeRedirect],
          'token_endpoint_auth_method': 'none',
        }),
      ),
    );
    return (await expectOAuthJson(response, 201))['client_id']! as String;
  }

  Future<AgentTokenLookup?> lookupAccess(String token) =>
      getIt<AgentAuthRepositoryPort>().lookupByHash(tokenHash(token));

  Future<void> expectTokenCounts({
    required int families,
    required int tokens,
  }) async {
    final counts = await query('''
SELECT (SELECT count(*) FROM public.agent_token_family),
       (SELECT count(*) FROM public.agent_token)
''');
    expect(counts.single, [families, tokens]);
  }

  // Give revocation tests a live token independently of the issuance endpoint.
  Future<IssuedTokens> seedFamilyForCode(String code) async {
    final repository = getIt<AgentAuthRepositoryPort>();
    final authorization = (await repository.readCode(tokenHash(code)))!;
    final familyId = const Uuid().v4();
    await repository.createFamily((
      id: familyId,
      grantId: authorization.grantId,
      resource: authorization.resource,
      scopes: authorization.scopes,
    ));
    final access = newTokenFixtureValue();
    final refresh = newTokenFixtureValue();
    for (final (token, kind) in [
      (access, AgentTokenKind.access),
      (refresh, AgentTokenKind.refresh),
    ]) {
      await repository.createToken((
        hash: tokenHash(token),
        familyId: familyId,
        kind: kind,
        expiresAt: DateTime.timestamp().add(const Duration(hours: 1)),
        rotatedTo: null,
        graceUntil: null,
        spentAt: null,
      ));
    }
    return (access: access, refresh: refresh);
  }
}

Future<Map<String, Object?>> expectOAuthJson(
  Response response,
  int status,
) async {
  final body = await response.readAsString();
  expect(response.statusCode, status, reason: 'OAuth response: $body');
  expect(response.headers['content-type'], startsWith('application/json'));
  return jsonDecode(body) as Map<String, Object?>;
}

Future<IssuedTokens> expectIssuedTokens(Response response) async {
  final body = await expectOAuthJson(response, 200);
  expect(body['access_token'], isNotEmpty);
  expect(body['refresh_token'], isNotEmpty);
  return (
    access: body['access_token']! as String,
    refresh: body['refresh_token']! as String,
  );
}

Future<void> expectOAuthError(Response response, String error) async {
  expect(await expectOAuthJson(response, 400), {'error': error});
}
