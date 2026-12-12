import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:logging/logging.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/session_controller.dart';
import 'package:tentura_server/domain/entity/account_session_entity.dart';
import 'package:tentura_server/domain/port/invitation_repository_port.dart';
import 'package:tentura_server/domain/port/session_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/session_access_token_contract.dart';

const _sessionId = 'Ss1';
const _cookieToken = 'opaque-token';

typedef _MintResult = FutureOr<Map<String, Object>>;
typedef _BaselineMint = Future<Map<String, Object>> Function(String);

final class _RecordingSigningKey extends EdDSAPrivateKey {
  _RecordingSigningKey()
    : super.fromPEM(Env.kJwtPrivateKey.replaceAll(r'\n', '\n'));

  int signingAttempts = 0;

  @override
  Uint8List get seed {
    signingAttempts++;
    return super.seed;
  }
}

final class _SigningEnv extends Env {
  _SigningEnv(this.signingKey) : super(environment: 'test');

  final _RecordingSigningKey signingKey;

  @override
  EdDSAPrivateKey get privateKey => signingKey;
}

final class _FakeSessionRepository implements SessionRepositoryPort {
  String? lastHash;
  String accountId = 'Uabc';
  String? credentialId;

  @override
  Future<({String token, AccountSessionEntity session})> create({
    required String accountId,
    required Duration expiresIn,
    String? credentialId,
  }) async => (
    token: 'tok',
    session: AccountSessionEntity(
      id: _sessionId,
      accountId: accountId,
      tokenHash: 'h',
      expiresAt: DateTime.timestamp().add(expiresIn),
    ),
  );

  @override
  Future<AccountSessionEntity?> findActiveByTokenHash(String tokenHash) async {
    lastHash = tokenHash;
    return AccountSessionEntity(
      id: _sessionId,
      accountId: accountId,
      credentialId: credentialId,
      tokenHash: tokenHash,
      expiresAt: DateTime.timestamp().add(const Duration(hours: 1)),
    );
  }

  @override
  Future<void> revokeByTokenHash(String tokenHash) async {}

  @override
  Future<void> revokeAllForAccount(String accountId) async {}
}

final class _FakeUserRepository implements UserRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _FakeInvitationRepository implements InvitationRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late _FakeSessionRepository sessionRepo;
  late AuthCase authCase;
  late SessionCase case_;
  late SessionController controller;
  late _RecordingSigningKey signingKey;

  setUp(() {
    sessionRepo = _FakeSessionRepository();
    signingKey = _RecordingSigningKey();
    final env = _SigningEnv(signingKey);
    authCase = AuthCase(
      _FakeUserRepository(),
      _FakeInvitationRepository(),
      env: env,
      logger: Logger('AuthCaseTest'),
    );
    case_ = SessionCase(
      sessionRepo,
      authCase,
      env: env,
      logger: Logger('SessionCaseTest'),
    );
    controller = SessionController(env, case_);
  });

  Future<Map<String, Object?>> exchangeSessionCookie() async {
    final response = await controller.accessToken(
      Request(
        'POST',
        Uri.parse('http://localhost/api/v2/session/access-token'),
        headers: {'cookie': '${case_.sessionCookieName()}=$_cookieToken'},
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return jsonDecode(body) as Map<String, Object?>;
  }

  test('resolveAccountId returns null for empty token', () async {
    expect(await case_.resolveAccountId(null), isNull);
    expect(await case_.resolveAccountId(''), isNull);
  });

  test('resolveAccountId hashes token and looks up session', () async {
    const token = 'opaque-token';
    expect(await case_.resolveAccountId(token), 'Uabc');
    expect(sessionRepo.lastHash, SessionCase.hashToken(token));
    expect(
      SessionCase.hashToken(token),
      '84d3f23da9b5f51b3269566eff05d3fb23607eeef89567f9cd280b90ca0dbc5c',
    );
  });

  test(
    'refuses to mint a token for a different account than the session owner',
    () async {
      sessionRepo.accountId = 'U000000000bbb';
      final session = (await case_.resolveSession(_cookieToken))!;
      const requestedAccount = 'U000000000abc';
      final Function mint = case_.accessTokenForAccount;
      // The baseline only accepts the account. Run it to observe its actual
      // signing behavior. The task leaves the session argument's layout open.
      final request = switch (mint) {
        final _MintResult Function(String, AccountSessionEntity)
        accessTokenForAccount =>
          () => accessTokenForAccount(requestedAccount, session),
        final _MintResult Function(
          String, {
          required AccountSessionEntity session,
        })
        accessTokenForAccount =>
          () => accessTokenForAccount(requestedAccount, session: session),
        final _BaselineMint accessTokenForAccount
            when accessTokenForAccount.runtimeType == _BaselineMint =>
          () => accessTokenForAccount(requestedAccount),
        _ => fail(
          'The mint entry point must accept both the requested account and the resolved session.',
        ),
      };
      final attemptsBefore = signingKey.signingAttempts;
      final rejected = await Future<Map<String, Object>>.sync(request).then(
        (_) => false,
        onError: (Object _) => true,
      );
      expect(
        (
          rejected: rejected,
          signingAttempts: signingKey.signingAttempts - attemptsBefore,
        ),
        (rejected: true, signingAttempts: 0),
      );
    },
  );

  test(
    'mints a bearer token bound to the session when the account matches',
    () async {
      const accountId = 'U000000000abc';
      sessionRepo
        ..accountId = accountId
        ..credentialId = 'Cdevice';
      final attemptsBefore = signingKey.signingAttempts;
      final body = await exchangeSessionCookie();

      expect(sessionRepo.lastHash, SessionCase.hashToken(_cookieToken));
      expect(signingKey.signingAttempts, greaterThan(attemptsBefore));
      expect(body['access_token'], isNotEmpty);
      expect(body['subject'], accountId);
      expect(body['token_type'], 'bearer');
      expect(body['expires_in'], greaterThan(0));
      final jwt = JWT.decode(body['access_token']! as String);
      final payload = jwt.payload as Map<String, Object?>;
      expect(jwt.subject, accountId);
      expect(
        {'sid': payload['sid'], 'cid': payload['cid']},
        {'sid': _sessionId, 'cid': 'Cdevice'},
      );
    },
  );

  test(
    'verifying a session token exposes its session and credential IDs',
    () async {
      const accountId = 'U000000000abc';
      sessionRepo
        ..accountId = accountId
        ..credentialId = 'Cdevice';
      final body = await exchangeSessionCookie();
      final token = body['access_token']! as String;
      final payload = JWT.decode(token).payload as Map<String, Object?>;

      final verified = authCase.parseAndVerifyJwt(token: token);

      expect(verified.sub, accountId);
      final claims = (sid: payload['sid'], cid: payload['cid']);
      expect(
        (
          claims: claims,
          verified: (sid: jwtSessionId(verified), cid: verified.credentialId),
        ),
        (
          claims: (sid: _sessionId, cid: 'Cdevice'),
          verified: (sid: _sessionId, cid: 'Cdevice'),
        ),
      );
    },
  );
}
