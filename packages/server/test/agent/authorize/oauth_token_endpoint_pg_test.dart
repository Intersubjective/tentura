@Tags(['pg', 'multi-connection'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../client/chatgpt_cimd_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'oauth_authorize_pg_fixture.dart';

const _jwtBearerGrant = 'urn:ietf:params:oauth:grant-type:jwt-bearer';
const _assertionFields = {
  'client_assertion_type':
      'urn:ietf:params:oauth:client-assertion-type:jwt-bearer',
  'client_assertion': 'x.y.z',
};

String _unsignedClientAssertion() {
  String encode(Map<String, String> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  final header = encode({'alg': 'none'});
  final claims = encode({'iss': chatGptClientId, 'sub': chatGptClientId});
  return '$header.$claims.';
}

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_TOKEN_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_token',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;
  setUpAll(() async {
    fixture = await startTokenFixture(target, maxConnectionCount: 4);
    await installChatGptCimdDocument();
  });
  setUp(() => fixture.reset());

  group('ChatGPT CIMD token exchange', () {
    Future<String> approveCode() =>
        fixture.approveCode(authorizeOverrides: chatGptAuthorizeParams);

    void expectBearerPair(Map<String, Object?> body) {
      expect(body['token_type'], 'Bearer');
      expect(
        body['access_token'],
        isA<String>().having((s) => s, 'value', isNotEmpty),
      );
      expect(
        body['refresh_token'],
        isA<String>().having((s) => s, 'value', isNotEmpty),
      );
      expect(body['scope'], tokenScopes.join(' '));
    }

    test('redeems an approved code without client authentication', () async {
      final code = await approveCode();
      final issued = await expectOAuthJson(
        await fixture.redeem(code, overrides: chatGptAuthorizeParams),
        200,
      );
      expectBearerPair(issued);
    });

    test(
      'ignores malformed assertions on code and refresh exchanges',
      () async {
        final code = await approveCode();
        final issued = await expectOAuthJson(
          await fixture.redeem(
            code,
            overrides: {
              ...chatGptAuthorizeParams,
              ..._assertionFields,
            },
          ),
          200,
        );
        expectBearerPair(issued);

        final refreshed = await expectOAuthJson(
          await fixture.postToken({
            'grant_type': 'refresh_token',
            'client_id': chatGptClientId,
            'refresh_token': issued['refresh_token']! as String,
            'resource': fixture.resource,
            ..._assertionFields,
          }),
          200,
        );
        expectBearerPair(refreshed);
        expect(refreshed['refresh_token'], isNot(issued['refresh_token']));
      },
    );

    for (final (label, error, overrides)
        in <(String, String, Map<String, String?> Function())>[
          (
            'does not replace the S256 verifier',
            'invalid_grant',
            () => {'code_verifier': 'x' * 43},
          ),
          (
            'does not override the client bound to the code',
            'invalid_grant',
            () => {'client_id': fixture.clientId},
          ),
          (
            'does not supply a missing client ID',
            'invalid_request',
            () => {'client_id': null},
          ),
        ]) {
      test('an unsigned assertion $label', () async {
        final code = await approveCode();
        await expectOAuthError(
          await fixture.redeem(
            code,
            overrides: {
              ...chatGptAuthorizeParams,
              ..._assertionFields,
              'client_assertion': _unsignedClientAssertion(),
              ...overrides(),
            },
          ),
          error,
        );
        await fixture.expectTokenCounts(families: 0, tokens: 0);
      });
    }

    test('does not enable the advertised JWT bearer grant', () async {
      final code = await approveCode();
      await expectOAuthError(
        await fixture.redeem(
          code,
          overrides: {
            ...chatGptAuthorizeParams,
            ..._assertionFields,
            'grant_type': _jwtBearerGrant,
            'assertion': _unsignedClientAssertion(),
          },
        ),
        'unsupported_grant_type',
      );
      await fixture.expectTokenCounts(families: 0, tokens: 0);
    });
  });

  group('OAuth authorization code exchange', () {
    test('replaying a used code revokes the family it issued', () async {
      final code = await fixture.approveCode();
      final issued = await expectIssuedTokens(await fixture.redeem(code));
      final otherFamily = await fixture.seedFamilyForCode(code);
      expect(await fixture.lookupAccess(issued.access), isNotNull);

      await expectOAuthError(await fixture.redeem(code), 'invalid_grant');

      expect(await fixture.lookupAccess(issued.access), isNull);
      expect(await fixture.lookupAccess(otherFamily.access), isNotNull);
    });

    test(
      'concurrent exchanges issue once and revoke the winning family',
      () async {
        final code = await fixture.approveCode();

        final responses = await Future.wait([
          fixture.redeem(code),
          fixture.redeem(code),
        ]);

        expect(
          responses.map((response) => response.statusCode),
          unorderedEquals([200, 400]),
        );
        final issued = await expectIssuedTokens(
          responses.singleWhere((response) => response.statusCode == 200),
        );
        await expectOAuthError(
          responses.singleWhere((response) => response.statusCode == 400),
          'invalid_grant',
        );
        expect(await fixture.lookupAccess(issued.access), isNull);
      },
    );

    test(
      'refuses a valid-length verifier that does not match the challenge',
      () async {
        final code = await fixture.approveCode();

        await expectOAuthError(
          await fixture.redeem(
            code,
            overrides: {
              'code_verifier':
                  'another-public-client-verifier-with-43-characters',
            },
          ),
          'invalid_grant',
        );
        await fixture.expectTokenCounts(families: 0, tokens: 0);
      },
    );

    test(
      'refuses a registered resource different from the authorized resource',
      () async {
        final code = await fixture.approveCode(scopes: ['tentura.read']);

        await expectOAuthError(
          await fixture.redeem(
            code,
            overrides: {'resource': fixture.limitedResource},
          ),
          'invalid_grant',
        );
        await fixture.expectTokenCounts(families: 0, tokens: 0);
      },
    );

    test(
      'returns invalid_target for a resource outside the registry',
      () async {
        final code = await fixture.approveCode();

        await expectOAuthError(
          await fixture.redeem(
            code,
            overrides: {'resource': 'https://unregistered.example/x'},
          ),
          'invalid_target',
        );
        await fixture.expectTokenCounts(families: 0, tokens: 0);
      },
    );

    test(
      'issues a token for the other registered resource when consent names it',
      () async {
        final audience = fixture.limitedResource;
        final code = await fixture.approveCode(
          audience: audience,
          scopes: ['tentura.read'],
        );

        final issued = await expectIssuedTokens(
          await fixture.redeem(code, overrides: {'resource': audience}),
        );

        final rows = await fixture.query(
          'SELECT f.resource FROM public.agent_token_family f '
          'JOIN public.agent_token t ON t.family_id = f.id '
          'WHERE t.token_hash = @hash',
          {'hash': tokenHash(issued.access)},
        );
        expect(rows.single.single, audience);
      },
    );

    test(
      'refuses a different registered client without minting tokens',
      () async {
        final code = await fixture.approveCode();
        final otherClient = await fixture.registerOtherClient();
        expect(otherClient, isNot(fixture.clientId));

        await expectOAuthError(
          await fixture.redeem(code, overrides: {'client_id': otherClient}),
          'invalid_grant',
        );
        await fixture.expectTokenCounts(families: 0, tokens: 0);
      },
    );

    test(
      'refuses a different redirect registered to the same client',
      () async {
        final code = await fixture.approveCode();

        await expectOAuthError(
          await fixture.redeem(
            code,
            overrides: {'redirect_uri': registeredLoopbackRedirect},
          ),
          'invalid_grant',
        );
        await fixture.expectTokenCounts(families: 0, tokens: 0);
      },
    );

    test(
      'refuses an expired authorization code without minting tokens',
      () async {
        final beforeApproval = DateTime.timestamp();
        final code = await fixture.approveCode();
        final afterApproval = DateTime.timestamp();
        final hash = tokenHash(code);
        final codeRow = await fixture.query(
          'SELECT expires_at FROM public.agent_auth_code WHERE code_hash = @hash',
          {'hash': hash},
        );
        final expiry = codeRow.single.single! as DateTime;
        expect(
          expiry.microsecondsSinceEpoch,
          inInclusiveRange(
            beforeApproval
                .add(const Duration(seconds: 59))
                .microsecondsSinceEpoch,
            afterApproval
                .add(const Duration(seconds: 61))
                .microsecondsSinceEpoch,
          ),
        );
        final expired = await fixture.query(
          "UPDATE public.agent_auth_code SET expires_at = now() - interval '1 second' "
          'WHERE code_hash = @hash',
          {'hash': hash},
        );
        expect(expired.affectedRows, 1);

        await expectOAuthError(await fixture.redeem(code), 'invalid_grant');
        await fixture.expectTokenCounts(families: 0, tokens: 0);
      },
    );

    test(
      'returns a one-hour bearer token and stores only credential hashes',
      () async {
        final code = await fixture.approveCode();
        final before = DateTime.timestamp();
        final response = await expectOAuthJson(await fixture.redeem(code), 200);
        final after = DateTime.timestamp();

        expect(response['token_type'], 'Bearer');
        expect(response['expires_in'], 3600);
        expect(response['scope'], tokenScopes.join(' '));
        final access = response['access_token']! as String;
        final refresh = response['refresh_token']! as String;
        expect(access, isNot(refresh));
        for (final token in [access, refresh]) {
          expect(token, matches(r'^[A-Za-z0-9_-]+={0,2}$'));
          expect(base64Url.decode(base64Url.normalize(token)), hasLength(32));
        }

        await fixture.expectTokenCounts(families: 1, tokens: 2);
        final rows = await fixture.query('''
SELECT t.kind, t.token_hash, t.expires_at, to_jsonb(t)::text AS contents,
       f.id::text AS family_id, f.resource, f.scopes
FROM public.agent_token t
JOIN public.agent_token_family f ON f.id = t.family_id
''');
        final stored = {
          for (final row in rows) row[0]! as String: row.toColumnMap(),
        };
        expect(stored.keys, unorderedEquals(['access', 'refresh']));
        expect(stored['access']!['token_hash'], tokenHash(access));
        expect(stored['refresh']!['token_hash'], tokenHash(refresh));
        expect(stored['access']!['family_id'], stored['refresh']!['family_id']);
        for (final row in stored.values) {
          expect(row['contents'], isNot(contains(access)));
          expect(row['contents'], isNot(contains(refresh)));
          expect(row['resource'], fixture.resource);
          expect(row['scopes'], unorderedEquals(tokenScopes));
        }
        final expiry = stored['access']!['expires_at']! as DateTime;
        expect(
          expiry.isBefore(before.add(const Duration(minutes: 59))),
          isFalse,
          reason: 'Access token expires too early: $expiry',
        );
        expect(
          expiry.isAfter(after.add(const Duration(minutes: 61))),
          isFalse,
          reason: 'Access token expires too late: $expiry',
        );
      },
    );
  });
}
