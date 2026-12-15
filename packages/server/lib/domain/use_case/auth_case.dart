import 'dart:async';
import 'dart:convert';
import 'package:uuid/uuid.dart';
import 'package:injectable/injectable.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:logging/logging.dart';

import 'package:tentura_root/domain/entity/auth_request_intent.dart';

import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/account_session_entity.dart';
import 'package:tentura_server/domain/entity/invite_accepted_notification_intent.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';
import 'package:tentura_server/domain/port/access_jwt_revocation_port.dart';
import 'package:tentura_server/domain/port/email_discoverability_port.dart';
import 'package:tentura_server/domain/port/invitation_repository_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_wake_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/env.dart';

import '../entity/jwt_entity.dart';
import '../enum.dart';
import '_use_case_base.dart';

@Injectable(order: 2)
final class AuthCase extends UseCaseBase {
  AuthCase(
    this._userRepository,
    this._invitationRepository, {
    required super.env,
    required super.logger,
    AttentionIntentCase? attentionIntents,
    TransactionalAttentionCase? attention,
    this._emailDiscoverability,
    this._unitOfWork,
    this._phantomMergeWake = const PhantomMergeWakePort.disabled(),
    this._accessJwtRevocation = const AccessJwtRevocationCheck.unavailable(),
  }) : _attentionIntents = attentionIntents,
       _attention = attention;

  @FactoryMethod()
  factory AuthCase.configured(
    UserRepositoryPort userRepository,
    InvitationRepositoryPort invitationRepository, {
    required AttentionIntentCase attentionIntents,
    required TransactionalAttentionCase attention,
    required EmailDiscoverabilityPort emailDiscoverability,
    required MutatingUnitOfWorkPort unitOfWork,
    required AccessJwtRevocationCheck accessJwtRevocation,
    required Env env,
    required Logger logger,
    PhantomMergeWakePort phantomMergeWake,
  }) = AuthCase;

  final UserRepositoryPort _userRepository;
  final InvitationRepositoryPort _invitationRepository;
  final AttentionIntentCase? _attentionIntents;
  final TransactionalAttentionCase? _attention;
  final EmailDiscoverabilityPort? _emailDiscoverability;
  final MutatingUnitOfWorkPort? _unitOfWork;
  final PhantomMergeWakePort _phantomMergeWake;
  final AccessJwtRevocationCheck _accessJwtRevocation;

  late final _roles = {UserRoles.user};

  late final _issuer = env.serverUri.toString();

  ///
  /// Parse and verify JWT issued before and signed with server private key
  ///
  JwtEntity parseAndVerifyJwt({
    required String token,
  }) {
    final jwt = JWT.verify(token, env.publicKey);
    final payload = jwt.payload as Map<String, Object?>;
    // Tokens minted before the role-name fix remain usable until expiry.
    const legacyRolePrefix = 'UserRoles.';
    final roleNames = (payload[AuthRequestIntent.keyRoles] as String? ?? '')
        .split(',')
        .map(
          (name) => name.startsWith(legacyRolePrefix)
              ? name.substring(legacyRolePrefix.length)
              : name,
        )
        .toSet();

    return JwtEntity(
      sub: jwt.subject!,
      roles: UserRoles.values.where((e) => roleNames.contains(e.name)).toSet(),
      sessionId: payload[_keySessionId] as String? ?? '',
      credentialId: payload[_keyCredentialId] as String? ?? '',
    )..validate();
  }

  /// Requires the bindings of a verified access token to remain active.
  FutureOr<bool> isAccessJwtActive(JwtEntity jwt) =>
      jwt.sessionId.isEmpty && jwt.credentialId.isEmpty
      ? true
      : _accessJwtRevocation.isActive(jwt);

  Future<JwtEntity> signIn({
    required String authRequestToken,
  }) async {
    final jwt = _verifyAuthRequest(authRequestToken);
    final publicKey =
        (jwt.payload as Map)[AuthRequestIntent.keyPublicKey] as String;
    final user = await _userRepository.getByCredential(
      type: CredentialType.ed25519Device.wire,
      identifier: publicKey,
    );
    // Carry the device credential id in the access token (`cid`) so the
    // session minted from it (`/session/from-bearer`) can attribute its
    // `account_session.credential_id` — an account may hold several device
    // keys, so an account-wide lookup would be ambiguous.
    final credentialId = await _userRepository.findCredentialId(
      type: CredentialType.ed25519Device,
      identifier: publicKey,
    );
    return _issueJwt(user.id, credentialId: credentialId);
  }

  Future<JwtEntity> signUp({
    required String authRequestToken,
    required String displayName,
    String? handle,
    bool? discoverability,
    void Function()? onRequestLapsed,
  }) async {
    final jwt = _verifyAuthRequest(authRequestToken);
    final payload = jwt.payload as Map<String, dynamic>;
    final publicKey = payload[AuthRequestIntent.keyPublicKey]! as String;
    if (handle != null && handle.trim().isNotEmpty) {
      final h = handle.trim().toLowerCase();
      if (!isValidUserHandleFormat(h)) {
        throw const IdWrongException(
          description:
              'Handle must be $kUserHandleMinLength–$kUserHandleMaxLength '
              'characters: lowercase letters, digits, underscore',
        );
      }
    }
    Future<UserEntity> createUser() => _userRepository.create(
      publicKey: publicKey,
      displayName: displayName,
      handle: handle,
    );
    final newUser = env.isNeedInvite
        ? switch (payload[AuthRequestIntentSignUp.keyCode]) {
            final String invitationId => await _createInvitedUser(
              invitationId: invitationId,
              publicKey: publicKey,
              displayName: displayName,
              handle: handle,
              discoverability: discoverability,
              onRequestLapsed: onRequestLapsed,
            ),
            _ => throw const IdWrongException(
              description: 'Invite attribute not found!',
            ),
          }
        : discoverability == null
        ? await createUser()
        : await _createUserWithDiscoverability(createUser, discoverability);
    return _issueJwt(newUser.id);
  }

  Future<UserEntity> _createUserWithDiscoverability(
    Future<UserEntity> Function() createUser,
    bool discoverability,
  ) {
    final unitOfWork =
        _unitOfWork ??
        (throw StateError('Signup discoverability requires a unit of work'));
    return unitOfWork.run(
      action: () async {
        final user = await createUser();
        await _saveDiscoverability(user.id, discoverability);
        return user;
      },
    );
  }

  Future<bool> _saveDiscoverability(String userId, bool discoverability) {
    final settings =
        _emailDiscoverability ??
        (throw StateError('Signup discoverability storage is unavailable'));
    return settings.setForAccount(userId: userId, enabled: discoverability);
  }

  /// Sign up by accepting an invite whose code is passed explicitly (GraphQL /
  /// native flows), unlike [signUp] which reads the code from the auth-request
  /// JWT payload. Creates the account + its `ed25519_device` credential, befriends the issuer, and forwards the beacon
  /// when the invite carries one (all inside `createInvited`).
  Future<JwtEntity> signUpWithInvite({
    required String authRequestToken,
    required String invitationId,
    required String displayName,
    String? handle,
  }) async {
    final jwt = _verifyAuthRequest(authRequestToken);
    final publicKey =
        (jwt.payload as Map)[AuthRequestIntent.keyPublicKey]! as String;
    if (handle != null && handle.trim().isNotEmpty) {
      final h = handle.trim().toLowerCase();
      if (!isValidUserHandleFormat(h)) {
        throw const IdWrongException(
          description:
              'Handle must be $kUserHandleMinLength–$kUserHandleMaxLength '
              'characters: lowercase letters, digits, underscore',
        );
      }
    }
    final newUser = await _createInvitedUser(
      invitationId: invitationId,
      publicKey: publicKey,
      displayName: displayName,
      handle: handle,
    );
    return _issueJwt(newUser.id);
  }

  Future<UserEntity> _createInvitedUser({
    required String invitationId,
    required String publicKey,
    required String displayName,
    String? handle,
    bool? discoverability,
    void Function()? onRequestLapsed,
  }) async {
    final invitation = await _invitationRepository.getById(
      invitationId: invitationId,
    );
    final attention = _attention!;
    Future<(UserEntity, bool)> acceptInvite() => attention.runAction(
      actorUserId: null,
      action: (transaction) async {
        String? lapsedRequestTitle;
        final user = await _userRepository.createInvited(
          invitationId: invitationId,
          publicKey: publicKey,
          displayName: displayName,
          handle: handle,
          onRequestLapsed: invitation?.beaconId == null
              ? null
              : (title) => lapsedRequestTitle = title,
          onPostForwardCreated: switch (invitation) {
            final invitation? when invitation.beaconId != null =>
              (beacon, recipientId) async {
                await transaction.record(
                  await _attentionIntents!.relayReceived(
                    beaconId: beacon.id,
                    senderId: invitation.issuer.id,
                    beaconAuthorId: beacon.author.id,
                    recipientIds: [recipientId],
                    beaconKind: beacon.kind,
                    sourceEventKey: 'invitation:$invitationId:forward',
                  ),
                );
              },
            _ => null,
          },
        );
        if (discoverability != null) {
          await _saveDiscoverability(user.id, discoverability);
        }
        if (invitation != null) {
          await transaction.record(
            await _attentionIntents!.inviteAccepted(
              notification: InviteAcceptedNotificationIntent(
                inviterUserId: invitation.issuer.id,
                accepterUserId: user.id,
                accepterDisplayName: user.displayName,
                actionUrl: '/#/profile/view/${user.id}',
                inviteOrigin: 'new_account',
                accepterHandle: user.handle,
              ),
              sourceEventKey: 'invitation:$invitationId:accepted',
              lapsedRequestTitle: lapsedRequestTitle,
            ),
          );
          await transaction.record(
            await _attentionIntents.mutualConnectionFormed(
              actorUserId: invitation.issuer.id,
              counterpartUserId: user.id,
              sourceEventKey: 'invitation:$invitationId:mutual',
              lapsedRequestTitle: lapsedRequestTitle,
            ),
          );
        }
        return (user, lapsedRequestTitle != null);
      },
    );
    final (user, requestLapsed) = await attention.retryOnConflict(acceptInvite);
    if (invitation?.phantomId != null) {
      await _phantomMergeWake.wake(invitationId);
    }
    if (requestLapsed) onRequestLapsed?.call();
    return user;
  }

  Future<bool> signOut({
    required JwtEntity jwt,
  }) async => true;

  /// Verify a device auth-request JWT (EdDSA, self-signed by the holder of the
  /// device private key) and return the embedded public key. Used by the
  /// credential-linking path to prove possession of a new device key before
  /// storing it as an `ed25519_device` credential.
  String verifyDeviceAuthRequest(String authRequestToken) =>
      (_verifyAuthRequest(authRequestToken).payload
              as Map)[AuthRequestIntent.keyPublicKey]
          as String;

  JWT _verifyAuthRequest(String token) {
    final jwtDecoded = JWT.decode(token);

    if (jwtDecoded.header?['alg'] != 'EdDSA') {
      throw JWTInvalidException('Wrong JWT algo!');
    }

    return JWT.verify(
      token,
      EdDSAPublicKey(
        base64Decode(
          base64.normalize(
            (jwtDecoded.payload as Map)[AuthRequestIntent.keyPublicKey]!
                as String,
          ),
        ),
      ),
    );
  }

  /// Short-lived API access token (Hasura V1 + V2 + WS).
  JwtEntity issueAccessToken(
    String accountId, {
    AccountSessionEntity? session,
  }) {
    if (session != null && session.accountId != accountId) {
      throw const UnauthorizedException(
        description: 'Session belongs to a different account',
      );
    }
    return _issueJwt(
      accountId,
      sessionId: session?.id,
      credentialId: session?.credentialId,
    );
  }

  JwtEntity _issueJwt(
    String subject, {
    String? sessionId,
    String? credentialId,
  }) {
    final jwtId = _uuid.v8();
    final hasCid = credentialId != null && credentialId.isNotEmpty;
    return JwtEntity(
      jti: jwtId,
      sub: subject,
      roles: _roles,
      iss: _issuer,
      exp: env.jwtExpiresIn.inSeconds,
      sessionId: sessionId ?? '',
      credentialId: hasCid ? credentialId : '',
      rawToken:
          JWT(
            {
              AuthRequestIntent.keyRoles: _roles
                  .map((role) => role.name)
                  .join(','),
              _keySessionId: ?sessionId,
              if (hasCid) _keyCredentialId: credentialId,
            },
            jwtId: jwtId,
            subject: subject,
            issuer: _issuer,
          ).sign(
            env.privateKey,
            algorithm: JWTAlgorithm.EdDSA,
            expiresIn: env.jwtExpiresIn,
          ),
    );
  }

  static const _uuid = Uuid();

  static const _keySessionId = 'sid';

  /// JWT claim carrying the authenticating `account_credential.id`.
  static const _keyCredentialId = 'cid';
}
