import 'dart:convert';

import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:test/test.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';

import 'package:tentura_server/env.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';
import 'package:tentura_server/domain/entity/invitation_entity.dart';
import 'package:tentura_server/domain/enum.dart';
import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_root/domain/entity/auth_request_intent.dart';

import 'invitation_case_mocks.mocks.dart';
import '../../support/session_access_token_contract.dart';
import '../../support/test_attention_harness.dart';

// Reuse the server's default Ed25519 key pair as the test "device key": the
// pair is self-consistent, so `_verifyAuthRequest` (which verifies the token
// against the public key embedded in its payload) accepts it.
final _publicKey = EdDSAPublicKey.fromPEM(
  Env.kJwtPublicKey.replaceAll(r'\n', '\n'),
);
final _privateKey = EdDSAPrivateKey.fromPEM(
  Env.kJwtPrivateKey.replaceAll(r'\n', '\n'),
);
final _pkB64 = base64UrlEncode(_publicKey.bytes);

String _authRequestToken({String? invitationId}) =>
    JWT({
      'pk': _pkB64,
      if (invitationId != null) AuthRequestIntentSignUp.keyCode: invitationId,
    }).sign(
      _privateKey,
      algorithm: JWTAlgorithm.EdDSA,
      expiresIn: const Duration(minutes: 5),
    );

void main() {
  late MockUserRepositoryPort userRepo;
  late MockInvitationRepositoryPort invitationRepo;
  late TestAttentionHarness attention;
  late AuthCase case_;

  setUp(() {
    userRepo = MockUserRepositoryPort();
    invitationRepo = MockInvitationRepositoryPort();
    when(
      invitationRepo.getById(invitationId: anyNamed('invitationId')),
    ).thenAnswer((_) async => null);
    attention = TestAttentionHarness();
    case_ = AuthCase(
      userRepo,
      invitationRepo,
      attentionIntents: attention.intents,
      attention: attention.transactional,
      env: Env(environment: Environment.test, isNeedInvite: true),
      logger: Logger('AuthCaseTest'),
    );
  });

  test(
    'signIn resolves the account via the ed25519_device credential',
    () async {
      when(
        userRepo.getByCredential(
          type: anyNamed('type'),
          identifier: anyNamed('identifier'),
        ),
      ).thenAnswer(
        (_) async => const UserEntity(id: 'Uacc', displayName: 'Bob'),
      );
      when(
        userRepo.findCredentialId(
          type: anyNamed('type'),
          identifier: anyNamed('identifier'),
        ),
      ).thenAnswer((_) async => 'Cdevice');

      final jwt = await case_.signIn(authRequestToken: _authRequestToken());

      expect(jwt.sub, 'Uacc');
      expect(jwt.credentialId, 'Cdevice');
      final payload = JWT.decode(jwt.rawToken).payload as Map<String, dynamic>;
      expect(payload['cid'], 'Cdevice');
      expect(payload, isNot(contains('sid')));
      verify(
        userRepo.getByCredential(type: 'ed25519_device', identifier: _pkB64),
      ).called(1);
      expect(jwtSessionId(jwt), '');
    },
  );

  test(
    'verifying an account-only access token exposes an empty session ID',
    () {
      const accountId = 'U000000000abc';
      final issued = case_.issueAccessToken(accountId);
      final payload =
          JWT.decode(issued.rawToken).payload as Map<String, Object?>;
      expect(payload, isNot(contains('sid')));
      expect(payload, isNot(contains('cid')));

      final verified = case_.parseAndVerifyJwt(token: issued.rawToken);

      expect(verified.sub, accountId);
      expect(jwtSessionId(verified), '');
    },
  );

  test(
    'an issued access token keeps the signed-in user role when verified',
    () {
      final issued = case_.issueAccessToken('U000000000abc');
      final verified = case_.parseAndVerifyJwt(token: issued.rawToken);

      expect(verified.roles, {UserRoles.user});
      expect(
        JWT.decode(issued.rawToken).payload,
        containsPair('roles', 'user'),
      );
    },
  );

  for (final role in UserRoles.values) {
    test('an unexpired legacy access token keeps the ${role.name} role', () {
      final token =
          JWT(
            {'roles': 'UserRoles.${role.name}'},
            subject: 'U000000000abc',
          ).sign(
            _privateKey,
            algorithm: JWTAlgorithm.EdDSA,
            expiresIn: const Duration(minutes: 5),
          );

      expect(case_.parseAndVerifyJwt(token: token).roles, {role});
    });
  }

  test(
    'signUpWithInvite creates the invited account and issues a session',
    () async {
      when(
        invitationRepo.getById(invitationId: 'Iabc'),
      ).thenAnswer(
        (_) async => InvitationEntity(
          id: 'Iabc',
          issuer: const UserEntity(id: 'Uissuer', displayName: 'Alice'),
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        ),
      );
      when(
        userRepo.createInvited(
          invitationId: anyNamed('invitationId'),
          publicKey: anyNamed('publicKey'),
          displayName: anyNamed('displayName'),
          handle: anyNamed('handle'),
        ),
      ).thenAnswer(
        (_) async => const UserEntity(id: 'Unew', displayName: 'Carol'),
      );

      final jwt = await case_.signUpWithInvite(
        authRequestToken: _authRequestToken(),
        invitationId: 'Iabc',
        displayName: 'Carol',
      );

      expect(jwt.sub, 'Unew');
      verify(
        userRepo.createInvited(
          invitationId: 'Iabc',
          publicKey: _pkB64,
          displayName: 'Carol',
        ),
      ).called(1);
      expect(attention.recorded, hasLength(2));
      expect(
        attention.recorded[0],
        isA<AttentionDispatchIntent>()
            .having(
              (intent) => intent.eventType,
              'eventType',
              AttentionEventType.inviteAccepted,
            )
            .having(
              (intent) => intent.recipients.single.recipientId,
              'recipient',
              'Uissuer',
            )
            .having((intent) => intent.actorUserId, 'actor', 'Unew'),
      );
      expect(
        attention.recorded[1],
        isA<AttentionDispatchIntent>()
            .having(
              (intent) => intent.eventType,
              'eventType',
              AttentionEventType.mutualConnectionFormed,
            )
            .having(
              (intent) => intent.recipients.single.recipientId,
              'recipient',
              'Unew',
            )
            .having((intent) => intent.actorUserId, 'actor', 'Uissuer'),
      );
    },
  );

  test('signUp with an auth-request invite emits inviteAccepted', () async {
    when(
      invitationRepo.getById(invitationId: 'IfromJwt'),
    ).thenAnswer(
      (_) async => InvitationEntity(
        id: 'IfromJwt',
        issuer: const UserEntity(id: 'Uissuer', displayName: 'Alice'),
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
    );
    when(
      userRepo.createInvited(
        invitationId: anyNamed('invitationId'),
        publicKey: anyNamed('publicKey'),
        displayName: anyNamed('displayName'),
        handle: anyNamed('handle'),
      ),
    ).thenAnswer(
      (_) async => const UserEntity(id: 'Unew', displayName: 'Carol'),
    );

    final jwt = await case_.signUp(
      authRequestToken: _authRequestToken(invitationId: 'IfromJwt'),
      displayName: 'Carol',
    );

    expect(jwt.sub, 'Unew');
    expect(attention.recorded, hasLength(2));
    expect(
      attention.recorded[0].eventType,
      AttentionEventType.inviteAccepted,
    );
    expect(attention.recorded[0].actorUserId, 'Unew');
    expect(
      attention.recorded[1].eventType,
      AttentionEventType.mutualConnectionFormed,
    );
    expect(attention.recorded[1].recipients.single.recipientId, 'Unew');
    expect(attention.recorded[1].actorUserId, 'Uissuer');
  });
}
