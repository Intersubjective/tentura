import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/account_credential_entity.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../authorize/oauth_page_test_support.dart';
import '../client/agent_client_pg_fixture.dart';
import 'oauth_email_test_support.dart';

const googleTestClientId = 'oauth-browser-test.apps.googleusercontent.com';
const oauthBrowserAccount = 'Uoauthbrowser';
const _googleAuthorizationHost = 'accounts.google.com';

Future<Connection> setUpGoogleDatabase(
  DisposablePgTarget target, {
  bool needInvite = false,
  bool preload = true,
}) => setUpAgentClientDatabase(
  target,
  isNeedInvite: needInvite,
  maxConnectionCount: 1,
  googleClientId: googleTestClientId,
  googleClientSecret: 'fake-google-client-secret',
  oauthPreloadEnabled: preload,
);

Future<Uri> openOAuthTransaction(OAuthAuthorizeFixture fixture) async {
  final login = await expectOAuthHtml(await fixture.authorize());
  final rows = await fixture.query(
    'SELECT id::text FROM public.oauth_authorize_tx WHERE state = @state',
    {'state': authorizeState},
  );
  expect(rows, hasLength(1));
  final tx = rows.single.single! as String;
  expectLoginPage(login, tx);
  return Uri.parse(fixture.origin).replace(
    path: '/oauth/authorize',
    queryParameters: {'tx': tx},
  );
}

String returnTo(Uri uri) => '${uri.path}?${uri.query}';

Future<List<String>> googleAccounts(
  OAuthAuthorizeFixture fixture,
  String subject,
) async {
  final rows = await fixture.query(
    'SELECT account_id FROM public.account_credential '
    'WHERE type = @type AND identifier = @subject',
    {'type': CredentialType.oidcGoogle.wire, 'subject': subject},
  );
  return rows.map((row) => row.single! as String).toList();
}

Future<int> googleSessionCount(
  OAuthAuthorizeFixture fixture, {
  String? account,
}) async {
  final rows = await fixture.query(
    'SELECT count(*) FROM public.account_session'
    '${account == null ? '' : ' WHERE account_id = @account'}',
    {'account': ?account},
  );
  return rows.single.single! as int;
}

Future<int> accountCount(OAuthAuthorizeFixture fixture) async {
  final rows = await fixture.query('SELECT count(*) FROM public."user"');
  return rows.single.single! as int;
}

final class GoogleSignIn {
  GoogleSignIn._(this.browser, this.start, this.startBody);

  final EmailBrowser browser;
  final Response start;
  final String startBody;

  static Future<GoogleSignIn> begin(
    OAuthAuthorizeFixture fixture, {
    String? returnTo,
    String? invite,
  }) async {
    final browser = EmailBrowser(fixture);
    final uri = browser.uri('/api/auth/google/start');
    final query = {'returnTo': ?returnTo, 'invite': ?invite};
    final start = await browser.send(
      query.isEmpty ? uri : uri.replace(queryParameters: query),
    );
    return GoogleSignIn._(browser, start, await start.readAsString());
  }

  Uri get providerUri {
    final uri = switch (start.statusCode) {
      302 => browser.uri(start.headers['location']!),
      200 => warmupDestination(start, startBody),
      _ => throw TestFailure(
        'Google sign-in failed to start (${start.statusCode}): $startBody',
      ),
    };
    expect(uri.host, _googleAuthorizationHost);
    expect(uri.path, '/o/oauth2/v2/auth');
    expect(uri.queryParameters['state'], isNotEmpty);
    expect(uri.queryParameters['nonce'], isNotEmpty);
    return uri;
  }

  Future<Response> complete({
    required String subject,
    String name = 'Google Profile Name',
    String? acceptLanguage,
  }) async {
    final provider = providerUri;
    final callback = Uri.parse(provider.queryParameters['redirect_uri']!);
    expect(callback.path, '/api/auth/google/callback');
    const code = 'fake-provider-code';
    const keyId = 'test-google-signing-key';
    final signingKey = SecretKey('test-only-google-oidc-signing-key');
    final token = JWT(
      {
        'iss': provider.origin,
        'aud': googleTestClientId,
        'sub': subject,
        'nonce': provider.queryParameters['nonce'],
        'name': name,
        'email': '$subject@example.test',
        'email_verified': true,
      },
      header: {'kid': keyId},
    ).sign(signingKey);

    // Stub the provider's HTTP replies. Tentura still generates the state,
    // handles the browser callback, checks the token, and writes to Postgres.
    return http.runWithClient(
      () => browser.send(
        callback.replace(
          queryParameters: {
            'code': code,
            'state': provider.queryParameters['state'],
          },
        ),
        acceptLanguage: acceptLanguage,
      ),
      () => MockClient((request) async {
        if (request.url == Uri.https('oauth2.googleapis.com', '/token')) {
          expect(request.method, 'POST');
          expect(request.bodyFields['code'], code);
          expect(request.bodyFields['code_verifier'], isNotEmpty);
          return http.Response(jsonEncode({'id_token': token}), 200);
        }
        expect(
          request.url,
          Uri.https('www.googleapis.com', '/oauth2/v3/certs'),
        );
        expect(request.method, 'GET');
        return http.Response(
          jsonEncode({
            'keys': [signingKey.toJWK(keyID: keyId)],
          }),
          200,
        );
      }),
    );
  }
}

Uri warmupDestination(Response response, String body) {
  expect(response.statusCode, 200, reason: body);
  expect(response.mimeType, 'text/html');
  expect(response.headers['location'], isNull);
  expect(body, contains('/wasm-preload-manifest.json'));
  expect(body, contains('/tentura-app-cache-sw.js'));
  final redirect = RegExp(r"\bconst REDIRECT = '([^']+)';").firstMatch(body);
  expect(redirect, isNotNull, reason: 'the warm-up page continues sign-in');
  return Uri.parse(redirect!.group(1)!);
}

Uri expectGoogleRedirect(Response response, Uri destination) {
  expect(
    response.statusCode,
    302,
    reason: 'Google callback should redirect directly to $destination',
  );
  expect(response.headers['location'], isNotEmpty);
  final redirect = destination.resolve(response.headers['location']!);
  expect(redirect, destination);
  return redirect;
}
