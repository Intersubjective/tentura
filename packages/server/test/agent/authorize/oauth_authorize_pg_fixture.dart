import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../client/agent_client_pg_fixture.dart';

const authorizeRedirect = 'https://garden.example.test/callback?channel=test';
const registeredLoopbackRedirect = 'http://127.0.0.1:53111/callback';
const authorizeState = 'opaque state & value=+';
const authorizeScopes = [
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
const authorizePolicy = {
  'confirm_mode': 'all_outward',
  'admission_mode': 'known_only',
  'daily_outward_budget': 37,
};

final authorizeChallenge = base64Url
    .encode(
      sha256
          .convert(
            utf8.encode('a-public-client-test-verifier-with-43-characters'),
          )
          .bytes,
    )
    .replaceAll('=', '');

typedef BrowserSession = ({String id, String user, String cookie});
typedef Consent = ({String tx, String csrf});

final class OAuthAuthorizeFixture {
  OAuthAuthorizeFixture._(this.target, this.writer, this.api, this.clientId);

  final DisposablePgTarget target;

  final Connection writer;
  final Handler api;
  final String clientId;

  String get origin => agentClientTestOrigin.origin;
  String get resource => agentClientTestOrigin.resolve('/mcp').toString();
  String get limitedResource =>
      agentClientTestOrigin.resolve('/calendar').toString();

  static Future<OAuthAuthorizeFixture> start(
    DisposablePgTarget target, {
    String clientName = 'Garden',
    Future<Connection> Function(DisposablePgTarget) setUpDatabase =
        setUpAgentClientDatabase,
  }) async {
    final writer = await setUpDatabase(target);
    final api = (await getIt.getAsync<RootRouter>()).routeHandler();
    final response = await api(
      Request(
        'POST',
        agentClientTestOrigin.resolve('/oauth/register'),
        headers: const {'content-type': 'application/json'},
        body: jsonEncode({
          'client_name': clientName,
          'redirect_uris': [authorizeRedirect, registeredLoopbackRedirect],
          'token_endpoint_auth_method': 'none',
        }),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 201, reason: body);
    final clientId = (jsonDecode(body) as Map<String, Object?>)['client_id'];
    expect(clientId, isA<String>().having((id) => id, 'id', isNotEmpty));
    final fixture = OAuthAuthorizeFixture._(
      target,
      writer,
      api,
      clientId! as String,
    );
    for (final (resource, scopes) in [
      (fixture.resource, authorizeScopes),
      (fixture.limitedResource, ['tentura.read']),
    ]) {
      await fixture.query(
        'INSERT INTO public.oauth_resource (uri, scopes) VALUES (@uri, @scopes) '
        'ON CONFLICT (uri) DO UPDATE SET scopes = EXCLUDED.scopes',
        {'uri': resource, 'scopes': TypedValue(Type.textArray, scopes)},
      );
    }
    await fixture.query(
      'INSERT INTO public."user" (id, display_name, public_key) '
      'VALUES (@id, @id, @key)',
      {'id': 'Uoauthbrowser', 'key': pgTestPublicKey('oauthauthorize', 1)},
    );
    return fixture;
  }

  Future<OAuthAuthorizeFixture> restartApi() async {
    final env = getIt<Env>();
    await getIt.reset();
    await configureDependencies(env);
    final restartedApi = (await getIt.getAsync<RootRouter>()).routeHandler();
    return OAuthAuthorizeFixture._(target, writer, restartedApi, clientId);
  }

  Future<Result> query(
    String sql, [
    Map<String, Object?> parameters = const {},
  ]) => writer.execute(Sql.named(sql), parameters: parameters);

  Future<void> reset() async {
    await query('DELETE FROM public.oauth_authorize_tx');
    await query('DELETE FROM public.agent_grant');
    await query('DELETE FROM public.oauth_rate_limit');
  }

  Future<BrowserSession> session({String user = 'Uoauthbrowser'}) async {
    final sessions = getIt<SessionCase>();
    final token = await sessions.createSession(accountId: user);
    final row = await query(
      'SELECT id FROM public.account_session WHERE token_hash = @hash '
      'AND account_id = @user AND revoked_at IS NULL AND expires_at > now()',
      {'hash': SessionCase.hashToken(token), 'user': user},
    );
    return (
      id: row.single.single! as String,
      user: user,
      cookie: '${sessions.sessionCookieName()}=$token',
    );
  }

  Future<Response> authorize({
    BrowserSession? session,
    String? acceptLanguage,
    String state = authorizeState,
    Map<String, String?> overrides = const {},
  }) async {
    final params = <String, String?>{
      'response_type': 'code',
      'client_id': clientId,
      'redirect_uri': authorizeRedirect,
      'state': state,
      'code_challenge': authorizeChallenge,
      'code_challenge_method': 'S256',
      'resource': resource,
      'scope': authorizeScopes.join(' '),
      ...overrides,
    };
    return api(
      Request(
        'GET',
        agentClientTestOrigin
            .resolve('/oauth/authorize')
            .replace(
              queryParameters: {
                for (final entry in params.entries)
                  if (entry.value != null) entry.key: entry.value,
              },
            ),
        headers: {
          if (session != null) 'cookie': session.cookie,
          'accept-language': ?acceptLanguage,
        },
      ),
    );
  }

  Future<Consent> consent(
    BrowserSession session, {
    String state = authorizeState,
  }) async {
    final response = await authorize(session: session, state: state);
    final csrf = await expectConsentToken(response);
    final tx = await query(
      'SELECT id::text FROM public.oauth_authorize_tx WHERE state = @state',
      {'state': state},
    );
    expect(tx, hasLength(1));
    return (tx: tx.single.single! as String, csrf: csrf);
  }

  Future<Response> decide({
    required String tx,
    required BrowserSession session,
    String? csrf,
    String decision = 'approve',
    List<String> scopes = authorizeScopes,
    String? originHeader,
    String? fetchSite,
  }) async => api(
    Request(
      'POST',
      agentClientTestOrigin.resolve('/oauth/authorize/decision'),
      headers: {
        'content-type': 'application/x-www-form-urlencoded',
        'cookie': session.cookie,
        'origin': ?originHeader,
        'sec-fetch-site': ?fetchSite,
      },
      body: Uri(
        queryParameters: {
          'tx': tx,
          'csrf': ?csrf,
          'decision': decision,
          'scope': scopes.join(' '),
          for (final entry in authorizePolicy.entries)
            entry.key: entry.value.toString(),
        },
      ).query,
    ),
  );

  Future<String> issuer() async {
    final response = await api(
      Request(
        'GET',
        agentClientTestOrigin.resolve(
          '/.well-known/oauth-authorization-server',
        ),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    final issuer = (jsonDecode(body) as Map<String, Object?>)['issuer'];
    expect(
      issuer,
      isA<String>().having((value) => value, 'issuer', isNotEmpty),
    );
    return issuer! as String;
  }

  Future<void> expectIssued({required int grants, required int codes}) async {
    final results = await query('''
SELECT (SELECT count(*) FROM public.agent_grant),
       (SELECT count(*) FROM public.agent_auth_code)
''');
    expect(results.single, [grants, codes], reason: 'grant and code counts');
  }
}

Future<String> expectAuthorizeAccepted(Response response) async {
  final body = await response.readAsString();
  expect(
    response.statusCode,
    inInclusiveRange(200, 399),
    reason: 'a valid authorization GET must reach login or consent: $body',
  );
  return body;
}

Future<String> expectConsentToken(Response response) async {
  final body = await expectAuthorizeAccepted(response);
  // The consent UI is developed separately. Read the token from the
  // response, independent of page layout or other form fields.
  Object? token = response.headers['x-csrf-token'];
  if (token == null && body.trimLeft().startsWith('{')) {
    final json = jsonDecode(body) as Map<String, Object?>;
    token = json['csrf'] ?? json['csrf_token'] ?? json['csrfToken'];
  }
  if (token == null) {
    for (final input in RegExp(
      r'<input\b[^>]*>',
      caseSensitive: false,
    ).allMatches(body)) {
      final tag = input.group(0)!;
      if (RegExp(
        r'''\bname\s*=\s*["'](?:csrf|csrf_token|csrfToken)["']''',
      ).hasMatch(tag)) {
        token = RegExp(
          r'''\bvalue\s*=\s*["']([^"']+)["']''',
        ).firstMatch(tag)?.group(1);
        break;
      }
    }
  }
  expect(
    token,
    isA<String>().having((value) => value, 'CSRF token', isNotEmpty),
  );
  return token! as String;
}
