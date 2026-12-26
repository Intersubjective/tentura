import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:injectable/injectable.dart' show Environment;
import 'package:test/test.dart';

import 'package:tentura_server/api/http/oauth_state_codec.dart';
import 'package:tentura_server/domain/entity/oidc_identity.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/env.dart';

void main() {
  late Env env;
  late OAuthStateCodec codec;

  setUp(() {
    env = Env(environment: Environment.test);
    codec = OAuthStateCodec(env);
  });

  /// A validly signed, unexpired token with arbitrary [claims].
  String sign(Map<String, Object?> claims) => JWT(claims).sign(
    env.privateKey,
    algorithm: JWTAlgorithm.EdDSA,
    expiresIn: const Duration(minutes: 5),
  );

  test('round-trip encodes authAttemptId', () {
    const payload = OAuthStatePayload(
      provider: OidcProviderId.google,
      state: 'state123',
      codeVerifier: 'verifier',
      nonce: 'nonce456',
      returnTo: 'https://app.example/',
      authAttemptId: 'Gabc1234567890',
    );
    final decoded = codec.decode(codec.encode(payload));
    expect(decoded.authAttemptId, payload.authAttemptId);
  });

  test('a confirmation keeps the attempt id and is no OAuth state', () {
    const payload = OidcConfirmationPayload(
      provider: OidcProviderId.telegram,
      identity: OidcIdentity(sub: 'sub', name: 'Ada', publicData: {'a': 1}),
      formToken: 'form',
      returnTo: '',
      authAttemptId: 'Gabc1234567890',
    );
    final token = codec.encodeConfirmation(payload);
    final decoded = codec.decodeConfirmation(token)!;
    expect(decoded.authAttemptId, payload.authAttemptId);
    expect(decoded.identity, payload.identity);
    expect(decoded.inviteId, isNull);
    expect(
      () => codec.decode(token),
      throwsA(isA<OidcStateMismatchException>()),
    );
  });

  test('round-trip encodes OAuth transaction payload', () {
    const payload = OAuthStatePayload(
      provider: OidcProviderId.google,
      state: 'state123',
      codeVerifier: 'verifier',
      nonce: 'nonce456',
      inviteId: 'Iabc',
      returnTo: 'https://app.example/',
    );
    final token = codec.encode(payload);
    final decoded = codec.decode(token);
    expect(decoded.state, payload.state);
    expect(decoded.codeVerifier, payload.codeVerifier);
    expect(decoded.nonce, payload.nonce);
    expect(decoded.inviteId, payload.inviteId);
    expect(decoded.returnTo, payload.returnTo);
    expect(decoded.linkAccountId, isNull);
  });

  test('round-trip encodes Settings link-mode linkAccountId', () {
    const payload = OAuthStatePayload(
      provider: OidcProviderId.google,
      state: 'state123',
      codeVerifier: 'verifier',
      nonce: 'nonce456',
      returnTo: 'https://app.example/#/settings/sign-in-methods?linked=google',
      linkAccountId: 'Uabc123456789012345678901234567890',
    );
    final decoded = codec.decode(codec.encode(payload));
    expect(decoded.linkAccountId, payload.linkAccountId);
  });

  test('decode throws on tampered token', () {
    expect(
      () => codec.decode('not-a-jwt'),
      throwsA(isA<OidcStateMismatchException>()),
    );
  });

  group('provider', () {
    for (final provider in OidcProviderId.values) {
      test('a state issued for ${provider.slug} decodes to it', () {
        final decoded = codec.decode(
          codec.encode(
            OAuthStatePayload(
              provider: provider,
              state: 'state123',
              codeVerifier: 'verifier',
              nonce: 'nonce456',
              returnTo: 'https://app.example/',
            ),
          ),
        );
        expect(decoded.provider, provider);
      });
    }

    test('a state without a provider is rejected', () {
      final token = sign({
        'state': 'state123',
        'cv': 'verifier',
        'nonce': 'nonce456',
        'returnTo': 'https://app.example/',
      });
      expect(
        () => codec.decode(token),
        throwsA(isA<OidcStateMismatchException>()),
      );
    });

    test('a state naming an unknown provider is rejected', () {
      final issued = codec.encode(
        const OAuthStatePayload(
          provider: OidcProviderId.google,
          state: 'state123',
          codeVerifier: 'verifier',
          nonce: 'nonce456',
          returnTo: 'https://app.example/',
        ),
      );
      final claims = JWT.decode(issued).payload as Map<String, dynamic>;
      // Find the provider by its value, so the claim may have any name.
      final providerClaims = [
        for (final MapEntry(:key, :value) in claims.entries)
          if (value == OidcProviderId.google.slug) key,
      ];
      expect(providerClaims, hasLength(1), reason: 'claims: ${claims.keys}');
      String withProvider(String name) => sign({
        for (final claim in ['state', 'cv', 'nonce', 'returnTo'])
          claim: claims[claim],
        providerClaims.single: name,
      });

      // The same token with a known name is accepted, so the name is what
      // gets the next one rejected.
      expect(
        codec.decode(withProvider(OidcProviderId.google.slug)).provider,
        OidcProviderId.google,
      );
      expect(
        () => codec.decode(withProvider('myspace')),
        throwsA(isA<OidcStateMismatchException>()),
      );
    });
  });
}
