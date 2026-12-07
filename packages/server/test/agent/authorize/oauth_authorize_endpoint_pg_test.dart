@Tags(['pg'])
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import 'oauth_authorize_pg_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_AUTHORIZE_ENDPOINT_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_authorize_get',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;
  setUpAll(() async => fixture = await OAuthAuthorizeFixture.start(target));
  setUp(() => fixture.reset());

  void expectNoCallbackCode(Response response) {
    final location = response.headers['location'] ?? '';
    expect(location, isNot(matches(RegExp('[?#&]code='))));
  }

  Future<void> expectRejected(
    Map<String, String?> overrides, {
    bool forbidCallback = false,
    Map<String, String?> validOverrides = const {},
  }) async {
    final response = await fixture.authorize(overrides: overrides);
    final location = response.headers['location'];
    final origin = Uri.parse(fixture.origin);
    final destination = location == null
        ? null
        : origin.resolve('/oauth/authorize').resolve(location);
    final sameOrigin =
        destination?.scheme == origin.scheme &&
        destination?.authority == origin.authority;
    final hasOAuthError =
        destination?.queryParameters['error']?.isNotEmpty ?? false;
    expect(
      (response.statusCode >= 400 && response.statusCode < 500) ||
          (response.statusCode >= 300 &&
              response.statusCode < 400 &&
              (sameOrigin || hasOAuthError)),
      isTrue,
      reason: 'invalid authorization returned HTTP ${response.statusCode}',
    );
    expectNoCallbackCode(response);
    if (forbidCallback) {
      final suppliedCallback = Uri.parse(
        overrides['redirect_uri'] ?? authorizeRedirect,
      );
      expect(destination, isNot(suppliedCallback));
    }
    expect(
      await fixture.query('SELECT id FROM public.oauth_authorize_tx'),
      isEmpty,
    );

    // Check an otherwise valid request through the same endpoint so a
    // missing route cannot satisfy the refusal.
    await expectAuthorizeAccepted(
      await fixture.authorize(overrides: validOverrides),
    );
    final stored = await fixture.query(
      'SELECT resource FROM public.oauth_authorize_tx',
    );
    expect(stored, [
      [validOverrides['resource'] ?? fixture.resource],
    ]);
  }

  group('OAuth authorization request', () {
    for (final (label, overrides, forbidCallback) in const [
      ('an unknown client', {'client_id': 'unregistered-client'}, true),
      (
        'a different HTTPS callback path',
        {'redirect_uri': 'https://garden.example.test/other?channel=test'},
        true,
      ),
      (
        'a different HTTPS callback port',
        {
          'redirect_uri':
              'https://garden.example.test:8443/callback?channel=test',
        },
        true,
      ),
      (
        'a different callback query',
        {'redirect_uri': 'https://garden.example.test/callback?channel=other'},
        true,
      ),
      (
        'a different loopback callback path',
        {'redirect_uri': 'http://127.0.0.1:53112/other'},
        true,
      ),
      ('a missing PKCE challenge', {'code_challenge': null}, false),
      ('a missing PKCE method', {'code_challenge_method': null}, false),
      ('a plain PKCE method', {'code_challenge_method': 'plain'}, false),
      (
        'an unregistered resource',
        {'resource': 'https://tentura.test/not-registered'},
        false,
      ),
      (
        'an unregistered scope',
        {'scope': 'tentura.read bogus.write'},
        false,
      ),
    ]) {
      test('refuses $label without storing a transaction', () async {
        await expectRejected(overrides, forbidCallback: forbidCallback);
      });
    }

    test('uses the requested resource’s own registered scope set', () async {
      final valid = {
        'resource': fixture.limitedResource,
        'scope': 'tentura.read',
      };
      await expectRejected(
        {...valid, 'scope': 'tentura.read trust.write'},
        validOverrides: valid,
      );
    });

    test(
      'retains the requested port for a registered loopback callback',
      () async {
        const redirect = 'http://127.0.0.1:53112/callback';
        await expectAuthorizeAccepted(
          await fixture.authorize(overrides: {'redirect_uri': redirect}),
        );
        expect(
          await fixture.query(
            'SELECT redirect_uri FROM public.oauth_authorize_tx',
          ),
          [
            [redirect],
          ],
        );
      },
    );

    test(
      'stores one unbound transaction for ten minutes before login',
      () async {
        await expectAuthorizeAccepted(await fixture.authorize());

        final rows = await fixture.query(
          'SELECT * FROM public.oauth_authorize_tx',
        );
        expect(rows, hasLength(1));
        final row = rows.single.toColumnMap();
        expect(row['client_id'], fixture.clientId);
        expect(row['redirect_uri'], authorizeRedirect);
        expect(row['state'], authorizeState);
        expect(row['code_challenge'], authorizeChallenge);
        expect(row['resource'], fixture.resource);
        expect(row['scopes'], unorderedEquals(authorizeScopes));
        final lifetime = (row['expires_at']! as DateTime).difference(
          row['created_at']! as DateTime,
        );
        expect(lifetime, const Duration(minutes: 10));
        expect(row['session_id'], isNull);
        expect(row['user_id'], isNull);
        expect(row['csrf_hash'], isNull);
      },
    );

    test(
      'binds authenticated consent to the session and hashes its CSRF token',
      () async {
        final session = await fixture.session();
        final response = await fixture.authorize(session: session);
        final csrf = await expectConsentToken(response);

        final rows = await fixture.query(
          'SELECT session_id, user_id, csrf_hash FROM public.oauth_authorize_tx',
        );
        expect(rows, hasLength(1));
        final row = rows.single.toColumnMap();
        expect(row['session_id'], session.id);
        expect(row['user_id'], session.user);
        expect(row['csrf_hash'], sha256.convert(utf8.encode(csrf)).toString());
        expect(row['csrf_hash'], isNot(csrf));
      },
    );

    test(
      'GET never issues a code or grant, with or without a session',
      () async {
        final session = await fixture.session();
        final signedOut = await fixture.authorize();
        final signedIn = await fixture.authorize(
          session: session,
          state: 'signed in',
        );

        expectNoCallbackCode(signedOut);
        expectNoCallbackCode(signedIn);
        await fixture.expectIssued(grants: 0, codes: 0);
        await expectAuthorizeAccepted(signedOut);
        await expectAuthorizeAccepted(signedIn);
      },
    );
  });
}
