import 'dart:convert';

import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:test/test.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';

import 'package:tentura_server/env.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/oidc_identity.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/oidc_provider_lookup.dart';
import 'package:tentura_server/domain/port/oidc_provider_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/credential_case.dart';
import 'package:tentura_server/domain/use_case/oidc_case.dart';

import 'invitation_case_mocks.mocks.dart';
import '../../support/build_test_invitation_case.dart';

final class _FakeOidcProvider implements OidcProviderPort {
  static const nativeIdentity = OidcIdentity(sub: 'google-sub', name: 'Ada');

  @override
  OidcProviderId get id => OidcProviderId.google;

  @override
  bool get isConfigured => false;

  @override
  Uri buildAuthorizeUri({
    required String redirectUri,
    required String state,
    required String codeChallenge,
    required String nonce,
  }) => throw UnimplementedError();

  @override
  Future<OidcIdentity> exchangeCode({
    required String code,
    required String redirectUri,
    required String codeVerifier,
    required String expectedNonce,
  }) => throw UnimplementedError();

  @override
  Future<OidcIdentity> verifyIdToken(
    String idToken, {
    String? expectedNonce,
  }) async => nativeIdentity;
}

// Reuse the server's default Ed25519 key pair as a test "device key" (the pair
// is self-consistent, so `verifyDeviceAuthRequest` accepts the auth-request).
final _publicKey = EdDSAPublicKey.fromPEM(
  Env.kJwtPublicKey.replaceAll(r'\n', '\n'),
);
final _privateKey = EdDSAPrivateKey.fromPEM(
  Env.kJwtPrivateKey.replaceAll(r'\n', '\n'),
);
final _pkB64 = base64UrlEncode(_publicKey.bytes);

String _authRequestToken() => JWT({'pk': _pkB64}).sign(
  _privateKey,
  algorithm: JWTAlgorithm.EdDSA,
  expiresIn: const Duration(minutes: 5),
);

AccountCredentialEntity _credential({
  String id = 'Cabc',
  String identifier = 'pk-1',
}) => AccountCredentialEntity(
  id: id,
  accountId: 'Uacc',
  type: CredentialType.ed25519Device,
  identifier: identifier,
);

void main() {
  // NOTE: the conflict / last-credential guards themselves live in
  // `UserRepository` (unique index + `FOR UPDATE` count) and need a real
  // Postgres to exercise. These unit tests cover `CredentialCase` wiring and
  // that repository exceptions propagate unchanged.
  late MockUserRepositoryPort userRepo;
  late CredentialCase case_;

  setUp(() {
    userRepo = MockUserRepositoryPort();
    final env = Env(environment: Environment.test);
    final invitationRepo = MockInvitationRepositoryPort();
    final authCase = AuthCase(
      userRepo,
      invitationRepo,
      env: env,
      logger: Logger('AuthCaseTest'),
    );
    final invitationCase = buildTestInvitationCase(
      invitationRepo: invitationRepo,
      userRepo: userRepo,
      beaconRepo: MockBeaconRepositoryPort(),
      friendshipLookup: MockVoteUserFriendshipLookupPort(),
      contactRepo: MockUserContactRepositoryPort(),
      env: env,
      logger: Logger('InvitationCaseTest'),
    );
    final credentialAuthCase = CredentialAuthCase(
      userRepo,
      MockVerifiedContactRepositoryPort(),
      invitationRepo,
      invitationCase,
      env: env,
      logger: Logger('CredentialAuthCaseTest'),
    );
    final oidcCase = OidcCase(
      credentialAuthCase,
      userRepo,
      env: env,
      logger: Logger('OidcCaseTest'),
    );
    case_ = CredentialCase(
      userRepo,
      authCase,
      _FakeOidcProvider(),
      OidcProviderLookup(const []),
      oidcCase,
      env: env,
      logger: Logger('CredentialCaseTest'),
    );
  });

  test('native Google linking stores an oidc:google credential', () async {
    const linked = AccountCredentialEntity(
      id: 'Cgoogle',
      accountId: 'Uacc',
      type: CredentialType.oidcGoogle,
      identifier: 'google-sub',
    );
    when(
      userRepo.linkCredentialToAccountStrict(
        accountId: anyNamed('accountId'),
        type: anyNamed('type'),
        identifier: anyNamed('identifier'),
        publicData: anyNamed('publicData'),
        contacts: anyNamed('contacts'),
      ),
    ).thenAnswer((_) async => linked);

    final result = await case_.linkGoogleNative(
      accountId: 'Uacc',
      idToken: 'id-token',
    );

    expect(result, same(linked));
    verify(
      userRepo.linkCredentialToAccountStrict(
        accountId: 'Uacc',
        type: CredentialType.oidcGoogle,
        identifier: 'google-sub',
        contacts: anyNamed('contacts'),
      ),
    ).called(1);
  });

  test('list returns the account credentials', () async {
    when(
      userRepo.listCredentials(accountId: anyNamed('accountId')),
    ).thenAnswer((_) async => [_credential()]);

    final result = await case_.list(accountId: 'Uacc');

    expect(result, hasLength(1));
    expect(result.single.id, 'Cabc');
    verify(userRepo.listCredentials(accountId: 'Uacc')).called(1);
  });

  test(
    'linkDevice verifies the auth-request and links the device key',
    () async {
      when(
        userRepo.addCredential(
          accountId: anyNamed('accountId'),
          type: anyNamed('type'),
          identifier: anyNamed('identifier'),
          publicData: anyNamed('publicData'),
        ),
      ).thenAnswer((_) async => _credential(identifier: _pkB64));

      final result = await case_.linkDevice(
        accountId: 'Uacc',
        authRequestToken: _authRequestToken(),
      );

      expect(result.identifier, _pkB64);
      verify(
        userRepo.addCredential(
          accountId: 'Uacc',
          type: CredentialType.ed25519Device,
          identifier: _pkB64,
        ),
      ).called(1);
    },
  );

  // #467: a device key row should say which device/browser it was added on.
  test('linkDevice keeps the device label in public_data', () async {
    when(
      userRepo.addCredential(
        accountId: anyNamed('accountId'),
        type: anyNamed('type'),
        identifier: anyNamed('identifier'),
        publicData: anyNamed('publicData'),
      ),
    ).thenAnswer((_) async => _credential(identifier: _pkB64));

    await case_.linkDevice(
      accountId: 'Uacc',
      authRequestToken: _authRequestToken(),
      deviceLabel: '  Chrome on\nLinux ',
    );

    verify(
      userRepo.addCredential(
        accountId: 'Uacc',
        type: CredentialType.ed25519Device,
        identifier: _pkB64,
        publicData: {'deviceLabel': 'Chrome on Linux'},
      ),
    ).called(1);
  });

  test(
    'linkDevice stores no public_data for a blank or non-text label',
    () async {
      when(
        userRepo.addCredential(
          accountId: anyNamed('accountId'),
          type: anyNamed('type'),
          identifier: anyNamed('identifier'),
          publicData: anyNamed('publicData'),
        ),
      ).thenAnswer((_) async => _credential(identifier: _pkB64));

      for (final label in <Object?>['   ', 42, null]) {
        await case_.linkDevice(
          accountId: 'Uacc',
          authRequestToken: _authRequestToken(),
          deviceLabel: label,
        );
      }

      verify(
        userRepo.addCredential(
          accountId: 'Uacc',
          type: CredentialType.ed25519Device,
          identifier: _pkB64,
        ),
      ).called(3);
    },
  );

  test('a long device label is cut to the stored maximum', () {
    final label = AccountCredentialEntity.normalizeDeviceLabel('x' * 500);
    expect(label, hasLength(AccountCredentialEntity.kDeviceLabelMaxLength));
  });

  test('deviceLabel reads the label back from public_data', () {
    const withLabel = AccountCredentialEntity(
      id: 'C1',
      accountId: 'Uacc',
      type: CredentialType.ed25519Device,
      identifier: 'pk',
      publicData: {'deviceLabel': 'Firefox on Windows'},
    );
    expect(withLabel.deviceLabel, 'Firefox on Windows');
    expect(_credential().deviceLabel, isNull);
  });

  test('linkDevice propagates a conflict from the repository', () async {
    when(
      userRepo.addCredential(
        accountId: anyNamed('accountId'),
        type: anyNamed('type'),
        identifier: anyNamed('identifier'),
        publicData: anyNamed('publicData'),
      ),
    ).thenThrow(const CredentialConflictException());

    expect(
      () => case_.linkDevice(
        accountId: 'Uacc',
        authRequestToken: _authRequestToken(),
      ),
      throwsA(isA<CredentialConflictException>()),
    );
  });

  test('remove delegates to the repository', () async {
    when(
      userRepo.removeCredential(
        accountId: anyNamed('accountId'),
        credentialId: anyNamed('credentialId'),
      ),
    ).thenAnswer((_) async {});

    await case_.remove(accountId: 'Uacc', credentialId: 'Cabc');

    verify(
      userRepo.removeCredential(accountId: 'Uacc', credentialId: 'Cabc'),
    ).called(1);
  });

  test(
    'remove propagates the last-credential guard from the repository',
    () async {
      when(
        userRepo.removeCredential(
          accountId: anyNamed('accountId'),
          credentialId: anyNamed('credentialId'),
        ),
      ).thenThrow(const LastCredentialException());

      expect(
        () => case_.remove(accountId: 'Uacc', credentialId: 'Cabc'),
        throwsA(isA<LastCredentialException>()),
      );
    },
  );
}
