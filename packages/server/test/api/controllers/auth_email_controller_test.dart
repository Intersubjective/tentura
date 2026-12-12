import 'dart:convert';

import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/auth_email_controller.dart';
import 'package:tentura_server/domain/entity/account_session_entity.dart';
import 'package:tentura_server/domain/entity/email_auth_peek.dart';
import 'package:tentura_server/domain/entity/email_auth_transaction_entity.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/email_auth_transaction_repository_port.dart';
import 'package:tentura_server/domain/entity/account_deletion_request_email_payload.dart';
import 'package:tentura_server/domain/entity/email_notification_content.dart';
import 'package:tentura_server/domain/port/email_sender_port.dart';
import 'package:tentura_server/domain/port/session_repository_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/email_auth_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';
import 'package:tentura_server/env.dart';

import '../../domain/use_case/invitation_case_mocks.mocks.dart';
import '../../support/build_test_invitation_case.dart';
import '../../support/invalid_json_body.dart';
import '../../support/shelf_test_peer.dart';
import '../../support/test_attention_harness.dart';

final class _FakeTxRepo implements EmailAuthTransactionRepositoryPort {
  EmailAuthTransactionEntity? _tx;
  var _consumed = false;
  final _createdByIpHash = <String, int>{};
  final checkedIpHashes = <String>[];

  /// Every token [peekByToken] was asked about, in order.
  final peekedTokens = <String>[];

  void seed(EmailAuthTransactionEntity tx) {
    _tx = tx;
    _consumed = false;
  }

  @override
  Future<String> create({
    required String normalizedEmail,
    required Duration expiresIn,
    required String userAgentHash,
    required String ipHash,
    String? inviteCode,
    String? linkAccountId,
    String? transactionId,
  }) async {
    _createdByIpHash.update(ipHash, (count) => count + 1, ifAbsent: () => 1);
    _tx = EmailAuthTransactionEntity(
      id: 'Etest',
      normalizedEmail: normalizedEmail,
      inviteCode: inviteCode,
      linkAccountId: linkAccountId,
      createdAt: DateTime.timestamp(),
      expiresAt: DateTime.timestamp().add(expiresIn),
    );
    return 'opaque-token';
  }

  @override
  Future<EmailAuthTokenPeekRow> peekByToken(String plaintextToken) async {
    peekedTokens.add(plaintextToken);
    if (plaintextToken.isEmpty || _tx == null) {
      return (status: EmailAuthTokenStatus.missing, tx: null);
    }
    if (_consumed) {
      return (status: EmailAuthTokenStatus.consumed, tx: _tx);
    }
    return (status: EmailAuthTokenStatus.valid, tx: _tx);
  }

  @override
  Future<EmailAuthTransactionEntity?> consumeByToken(
    String plaintextToken,
  ) async {
    if (_tx == null || _consumed) return null;
    _consumed = true;
    return _tx;
  }

  @override
  Future<int> countRecentByEmail({
    required String normalizedEmail,
    required Duration window,
  }) async => 0;

  @override
  Future<int> countRecentByIpHash({
    required String ipHash,
    required Duration window,
  }) async {
    checkedIpHashes.add(ipHash);
    return _createdByIpHash[ipHash] ?? 0;
  }

  @override
  Future<int> countRecentByInviteCode({
    required String inviteCode,
    required Duration window,
  }) async => 0;
}

final class _FakeEmailSender implements EmailSenderPort {
  final recipients = <String>[];

  @override
  Future<void> sendMagicLink({
    required String to,
    required String verifyUrl,
    String? inviterName,
  }) async {
    recipients.add(to);
  }

  @override
  Future<void> sendNotificationEmail({
    required String to,
    required String locale,
    required EmailNotificationContent content,
    String? listUnsubscribeUrl,
  }) async {}

  @override
  Future<void> sendDigestEmail({
    required String to,
    required String locale,
    required EmailDigestContent content,
    String? listUnsubscribeUrl,
  }) async {}

  @override
  Future<void> sendAccountDeletionRequestAdminEmail({
    required String to,
    required AccountDeletionRequestEmailPayload payload,
  }) async {}

  @override
  Future<void> sendAccountDeletionRequestUserConfirmation({
    required String to,
    required AccountDeletionRequestEmailPayload payload,
  }) async {}
}

final class _FakeSessionRepo implements SessionRepositoryPort {
  @override
  Future<({String token, AccountSessionEntity session})> create({
    required String accountId,
    required Duration expiresIn,
    String? credentialId,
  }) async => (
    token: 'sess-tok',
    session: AccountSessionEntity(
      id: 'Ss1',
      accountId: accountId,
      tokenHash: 'h',
      expiresAt: DateTime.timestamp().add(expiresIn),
    ),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

EmailAuthCase _buildEmailAuthCase({
  required Env env,
  required _FakeTxRepo txRepo,
  required MockUserRepositoryPort userRepo,
  required MockVerifiedContactRepositoryPort contactRepo,
  _FakeEmailSender? sender,
}) {
  final invitationRepo = MockInvitationRepositoryPort();
  when(
    invitationRepo.getById(invitationId: anyNamed('invitationId')),
  ).thenAnswer((_) async => null);
  final attention = TestAttentionHarness();
  final invitationCase = buildTestInvitationCase(
    invitationRepo: invitationRepo,
    userRepo: userRepo,
    beaconRepo: MockBeaconRepositoryPort(),
    friendshipLookup: MockVoteUserFriendshipLookupPort(),
    contactRepo: MockUserContactRepositoryPort(),
    attention: attention,
    env: env,
    logger: Logger('AuthEmailControllerTest'),
  );
  final credentialAuthCase = CredentialAuthCase(
    userRepo,
    contactRepo,
    invitationRepo,
    invitationCase,
    attentionIntents: attention.intents,
    attention: attention.transactional,
    env: env,
    logger: Logger('AuthEmailControllerTest'),
  );
  final sessionCase = SessionCase(
    _FakeSessionRepo(),
    AuthCase(
      userRepo,
      invitationRepo,
      env: env,
      logger: Logger('AuthEmailControllerTest'),
    ),
    env: env,
    logger: Logger('AuthEmailControllerTest'),
  );
  return EmailAuthCase(
    txRepo,
    sender ?? _FakeEmailSender(),
    credentialAuthCase,
    userRepo,
    sessionCase,
    env: env,
    logger: Logger('AuthEmailControllerTest'),
  );
}

void main() {
  late AuthEmailController controller;
  late _FakeTxRepo txRepo;
  late Env env;

  void configureController({_FakeEmailSender? sender}) {
    txRepo = _FakeTxRepo();
    env = Env(
      environment: 'test',
      publicOrigin: 'https://dev.tentura.io',
      isNeedInvite: false,
      resendApiKey: sender == null ? null : 'test-resend-key',
      resendFromEmail: sender == null ? null : 'Tentura <auth@tentura.test>',
      emailAuthMaxPerIp: sender == null ? null : 2,
    );
    final userRepo = MockUserRepositoryPort();
    when(
      userRepo.findCredentialId(
        type: anyNamed('type'),
        identifier: anyNamed('identifier'),
      ),
    ).thenAnswer((_) async => 'Ccred');
    final emailAuthCase = _buildEmailAuthCase(
      env: env,
      txRepo: txRepo,
      userRepo: userRepo,
      contactRepo: MockVerifiedContactRepositoryPort(),
      sender: sender,
    );
    controller = AuthEmailController(
      env,
      emailAuthCase,
      SessionCase(
        _FakeSessionRepo(),
        AuthCase(
          userRepo,
          MockInvitationRepositoryPort(),
          env: env,
          logger: Logger('AuthEmailControllerTest'),
        ),
        env: env,
        logger: Logger('AuthEmailControllerTest'),
      ),
    );
  }

  setUp(configureController);

  test(
    'forwarded addresses from a direct peer cannot extend email sign-in allowance',
    () async {
      final sender = _FakeEmailSender();
      configureController(sender: sender);
      const peer = '203.0.113.9';
      const addresses = [
        'one@example.com',
        'two@example.com',
        'three@example.com',
      ];
      for (final (index, address) in addresses.indexed) {
        final response = await controller.start(
          Request(
            'POST',
            Uri.parse('https://dev.tentura.io/api/v2/auth/email/start'),
            headers: {
              'content-type': 'application/json',
              'x-forwarded-for': '198.51.100.${index + 1}',
            },
            context: shelfTestPeer(peer),
            body: jsonEncode({'email': address}),
          ),
        );
        expect(response.statusCode, 200);
        expect(
          jsonDecode(await response.readAsString()),
          containsPair('ok', true),
        );
      }

      expect(sender.recipients, addresses.take(env.emailAuthMaxPerIp).toList());
      expect(
        txRepo.checkedIpHashes,
        List.filled(addresses.length, EmailAuthCase.hashFingerprint(peer)),
      );
    },
  );

  test('GET verify renders confirm without consuming token', () async {
    txRepo.seed(
      EmailAuthTransactionEntity(
        id: 'E1',
        normalizedEmail: 'get@example.com',
        createdAt: DateTime.timestamp(),
        expiresAt: DateTime.timestamp().add(const Duration(minutes: 15)),
      ),
    );

    final res = await controller.verifyGet(
      Request(
        'GET',
        Uri.parse('https://dev.tentura.io/auth/email/verify?t=opaque-token'),
      ),
    );

    expect(res.statusCode, 200);
    expect(await res.readAsString(), contains('Continue to Tentura'));
    final peek = await txRepo.peekByToken('opaque-token');
    expect(peek.status, EmailAuthTokenStatus.valid);
  });

  test('POST verify sets session cookie and redirects', () async {
    txRepo.seed(
      EmailAuthTransactionEntity(
        id: 'E2',
        normalizedEmail: 'post@example.com',
        inviteCode: 'Iabc',
        createdAt: DateTime.timestamp(),
        expiresAt: DateTime.timestamp().add(const Duration(minutes: 15)),
      ),
    );
    final userRepo = MockUserRepositoryPort();
    final contactRepo = MockVerifiedContactRepositoryPort();
    when(
      userRepo.getByCredential(
        type: anyNamed('type'),
        identifier: anyNamed('identifier'),
      ),
    ).thenThrow(const IdNotFoundException());
    when(contactRepo.findAccountIdsByContacts(any)).thenAnswer((_) async => {});
    when(
      userRepo.createInvitedWithCredential(
        invitationId: anyNamed('invitationId'),
        type: anyNamed('type'),
        identifier: anyNamed('identifier'),
        displayName: anyNamed('displayName'),
        handle: anyNamed('handle'),
        publicData: anyNamed('publicData'),
        contacts: anyNamed('contacts'),
      ),
    ).thenAnswer(
      (_) async => const UserEntity(id: 'Unew', displayName: 'post'),
    );
    when(
      userRepo.findCredentialId(
        type: anyNamed('type'),
        identifier: anyNamed('identifier'),
      ),
    ).thenAnswer((_) async => 'Ccred');

    final emailAuthCase = _buildEmailAuthCase(
      env: env,
      txRepo: txRepo,
      userRepo: userRepo,
      contactRepo: contactRepo,
    );
    final sessionCase = SessionCase(
      _FakeSessionRepo(),
      AuthCase(
        userRepo,
        MockInvitationRepositoryPort(),
        env: env,
        logger: Logger('AuthEmailControllerTest'),
      ),
      env: env,
      logger: Logger('AuthEmailControllerTest'),
    );
    controller = AuthEmailController(env, emailAuthCase, sessionCase);

    final res = await controller.verifyPost(
      Request(
        'POST',
        Uri.parse('https://dev.tentura.io/auth/email/verify'),
        body: 't=opaque-token',
        headers: {'content-type': 'application/x-www-form-urlencoded'},
      ),
    );

    expect(res.statusCode, 302);
    expect(res.headers['location'], contains('/invite/Iabc'));
    // New account: landing shows the post-signup name + onboarding flow.
    expect(res.headers['location'], contains('signed_in=1'));
    expect(res.headers['location'], contains('new=1'));
    expect(res.headers['set-cookie'], contains(kCookieSessionName));
  });

  test('POST start returns attemptId for valid JSON', () async {
    final res = await controller.start(
      Request(
        'POST',
        Uri.parse('https://dev.tentura.io/api/v2/auth/email/start'),
        body: '{"email":"a@example.com"}',
        headers: {'content-type': 'application/json'},
      ),
    );
    expect(res.statusCode, 200);
    final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
    expect(body['ok'], true);
    expect(body['attemptId'], startsWith('E'));
  });

  test(
    'POST start answers 400 invalid_email for a malformed address',
    () async {
      final res = await controller.start(
        Request(
          'POST',
          Uri.parse('https://dev.tentura.io/api/v2/auth/email/start'),
          body: '{"email":"nope"}',
          headers: {'content-type': 'application/json'},
        ),
      );
      expect(res.statusCode, 400);
      final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      expect(body, {'ok': false, 'error': 'invalid_email'});
    },
  );

  group('JSON body (pinned to main before readJsonObject, 4f40b9652)', () {
    Request jsonRequest(
      String path,
      String rawBody, {
      Map<String, Object>? context,
    }) => Request(
      'POST',
      Uri.parse('https://dev.tentura.io$path'),
      body: rawBody,
      headers: {'content-type': 'application/json'},
      context: context,
    );

    const jwtContext = {kContextJwtKey: JwtEntity(sub: 'Ulink')};

    kInvalidJsonBodies.forEach((name, rawBody) {
      test('start: 400 invalid JSON body on $name', () async {
        await expectInvalidJsonBody400(
          await controller.start(
            jsonRequest('/api/v2/auth/email/start', rawBody),
          ),
        );
      });

      test('testLogin: 400 invalid JSON body on $name', () async {
        final qaController = AuthEmailController(
          Env(
            environment: Environment.test,
            publicOrigin: 'https://dev.tentura.io',
            qaSimpleLoginMode: true,
          ),
          _buildEmailAuthCase(
            env: env,
            txRepo: txRepo,
            userRepo: MockUserRepositoryPort(),
            contactRepo: MockVerifiedContactRepositoryPort(),
          ),
          SessionCase(
            _FakeSessionRepo(),
            AuthCase(
              MockUserRepositoryPort(),
              MockInvitationRepositoryPort(),
              env: env,
              logger: Logger('AuthEmailControllerTest'),
            ),
            env: env,
            logger: Logger('AuthEmailControllerTest'),
          ),
        );
        await expectInvalidJsonBody400(
          await qaController.testLogin(
            jsonRequest('/api/v2/auth/email/test-login', rawBody),
          ),
        );
      });

      test('linkStart: 400 invalid JSON body on $name', () async {
        await expectInvalidJsonBody400(
          await controller.linkStart(
            jsonRequest(
              '/api/v2/auth/email/link/start',
              rawBody,
              context: jwtContext,
            ),
          ),
        );
      });
    });

    test('linkStart: a JSON object passes the body gate', () async {
      final res = await controller.linkStart(
        jsonRequest(
          '/api/v2/auth/email/link/start',
          '{"email":"link@example.com"}',
          context: jwtContext,
        ),
      );
      expect(res.statusCode, 200);
      expect(jsonDecode(await res.readAsString()), {'ok': true});
    });

    group('verifyPost token from a JSON body', () {
      // The missing-token page, as the (unchanged) form path renders it.
      Future<String> missingTokenPage() async {
        final res = await controller.verifyPost(
          Request(
            'POST',
            Uri.parse('https://dev.tentura.io/auth/email/verify'),
            body: 't=',
            headers: {'content-type': 'application/x-www-form-urlencoded'},
          ),
        );
        expect(res.statusCode, 400);
        return res.readAsString();
      }

      // Main read `body['t'] as String? ?? ''` inside a try/catch that
      // answered '' on any error: invalid JSON, a non-object, a missing or a
      // non-string `t` all fall back to '' — the 400 missing-token page,
      // with no token lookup.
      for (final MapEntry(key: name, value: rawBody) in <String, String>{
        ...kInvalidJsonBodies,
        'an object without t': '{}',
        'a null t': '{"t":null}',
        'a numeric t': '{"t":5}',
        'a list t': '{"t":["tok"]}',
        'an empty t': '{"t":""}',
      }.entries) {
        test('falls back to an empty token on $name', () async {
          final expectedPage = await missingTokenPage();
          final res = await controller.verifyPost(
            jsonRequest('/auth/email/verify', rawBody),
          );
          expect(res.statusCode, 400);
          expect(res.headers['content-type'], 'text/html; charset=utf-8');
          expect(await res.readAsString(), expectedPage);
          expect(txRepo.peekedTokens, isEmpty);
        });
      }

      test('reads a string t', () async {
        await controller.verifyPost(
          jsonRequest('/auth/email/verify', '{"t":"opaque-token"}'),
        );
        expect(txRepo.peekedTokens.firstOrNull, 'opaque-token');
      });
    });
  });

  group('testLogin', () {
    Request qaRequest(String body) => Request(
      'POST',
      Uri.parse('https://dev.tentura.io/api/v2/auth/email/test-login'),
      body: body,
      headers: {'content-type': 'application/json'},
    );

    AuthEmailController buildQaController({
      required Env qaEnv,
      required MockUserRepositoryPort userRepo,
      required MockVerifiedContactRepositoryPort contactRepo,
    }) {
      when(
        userRepo.findCredentialId(
          type: anyNamed('type'),
          identifier: anyNamed('identifier'),
        ),
      ).thenAnswer((_) async => 'Ccred');
      final emailAuthCase = _buildEmailAuthCase(
        env: qaEnv,
        txRepo: txRepo,
        userRepo: userRepo,
        contactRepo: contactRepo,
      );
      return AuthEmailController(
        qaEnv,
        emailAuthCase,
        SessionCase(
          _FakeSessionRepo(),
          AuthCase(
            userRepo,
            MockInvitationRepositoryPort(),
            env: qaEnv,
            logger: Logger('AuthEmailControllerTest'),
          ),
          env: qaEnv,
          logger: Logger('AuthEmailControllerTest'),
        ),
      );
    }

    test('returns 404 when QA simple login is disabled', () async {
      final disabled = Env(
        environment: Environment.test,
        publicOrigin: 'https://dev.tentura.io',
        qaSimpleLoginMode: false,
      );
      final userRepo = MockUserRepositoryPort();
      final contactRepo = MockVerifiedContactRepositoryPort();
      final res =
          await buildQaController(
            qaEnv: disabled,
            userRepo: userRepo,
            contactRepo: contactRepo,
          ).testLogin(
            qaRequest('{"email":"u@test.tentura.local"}'),
          );
      expect(res.statusCode, 404);
    });

    test('returns 400 for non-QA email domain', () async {
      final qaEnv = Env(
        environment: Environment.test,
        publicOrigin: 'https://dev.tentura.io',
        qaSimpleLoginMode: true,
      );
      final userRepo = MockUserRepositoryPort();
      final contactRepo = MockVerifiedContactRepositoryPort();
      final res =
          await buildQaController(
            qaEnv: qaEnv,
            userRepo: userRepo,
            contactRepo: contactRepo,
          ).testLogin(
            qaRequest('{"email":"u@example.com"}'),
          );
      expect(res.statusCode, 400);
    });

    test('existing account returns session cookie without new=1', () async {
      final qaEnv = Env(
        environment: Environment.test,
        publicOrigin: 'https://dev.tentura.io',
        qaSimpleLoginMode: true,
        isNeedInvite: true,
      );
      final userRepo = MockUserRepositoryPort();
      final contactRepo = MockVerifiedContactRepositoryPort();
      when(
        userRepo.getByCredential(
          type: anyNamed('type'),
          identifier: 'u@test.tentura.local',
        ),
      ).thenAnswer(
        (_) async => const UserEntity(id: 'Uexist', displayName: 'u'),
      );
      when(
        userRepo.addVerifiedContacts(
          accountId: anyNamed('accountId'),
          source: anyNamed('source'),
          contacts: anyNamed('contacts'),
        ),
      ).thenAnswer((_) async {});

      final res =
          await buildQaController(
            qaEnv: qaEnv,
            userRepo: userRepo,
            contactRepo: contactRepo,
          ).testLogin(
            qaRequest('{"email":"u@test.tentura.local"}'),
          );

      expect(res.statusCode, 200);
      final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      expect(body['ok'], true);
      expect(body['immediate'], true);
      expect(body['isNewAccount'], false);
      expect(body['redirectUrl'], 'https://dev.tentura.io/');
      expect(res.headers['set-cookie'], contains(kCookieSessionName));
    });

    test('new account returns session cookie with new=1', () async {
      final qaEnv = Env(
        environment: Environment.test,
        publicOrigin: 'https://dev.tentura.io',
        qaSimpleLoginMode: true,
        isNeedInvite: true,
      );
      final userRepo = MockUserRepositoryPort();
      final contactRepo = MockVerifiedContactRepositoryPort();
      when(
        userRepo.getByCredential(
          type: anyNamed('type'),
          identifier: anyNamed('identifier'),
        ),
      ).thenThrow(const IdNotFoundException());
      when(
        contactRepo.findAccountIdsByContacts(any),
      ).thenAnswer((_) async => {});
      when(
        userRepo.createWithCredential(
          type: anyNamed('type'),
          identifier: 'u@test.tentura.local',
          displayName: anyNamed('displayName'),
          handle: anyNamed('handle'),
          publicData: anyNamed('publicData'),
          contacts: anyNamed('contacts'),
        ),
      ).thenAnswer(
        (_) async => const UserEntity(id: 'Unew', displayName: 'u'),
      );

      final res =
          await buildQaController(
            qaEnv: qaEnv,
            userRepo: userRepo,
            contactRepo: contactRepo,
          ).testLogin(
            qaRequest('{"email":"u@test.tentura.local"}'),
          );

      expect(res.statusCode, 200);
      final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      expect(body['immediate'], true);
      expect(body['isNewAccount'], true);
      expect(body['redirectUrl'], contains('signed_in=1'));
      expect(body['redirectUrl'], contains('new=1'));
      expect(res.headers['set-cookie'], contains(kCookieSessionName));
    });
    // #788 (TENTURA-LANDING-R on /invite/): a QA test login for a new address
    // on a used or expired invite is an expected answer, not a 500.
    for (final (description, error) in [
      ('Invitation already used!', 'invite_used'),
      ('Invitation expired!', 'invite_expired'),
      ('Can`t update invitation!', 'invite_invalid'),
    ]) {
      test('new account on a bad invite answers 409 $error', () async {
        final qaEnv = Env(
          environment: Environment.test,
          publicOrigin: 'https://dev.tentura.io',
          qaSimpleLoginMode: true,
          isNeedInvite: true,
        );
        final userRepo = MockUserRepositoryPort();
        final contactRepo = MockVerifiedContactRepositoryPort();
        when(
          userRepo.getByCredential(
            type: anyNamed('type'),
            identifier: anyNamed('identifier'),
          ),
        ).thenThrow(const IdNotFoundException());
        when(
          contactRepo.findAccountIdsByContacts(any),
        ).thenAnswer((_) async => {});
        when(
          userRepo.createInvitedWithCredential(
            invitationId: anyNamed('invitationId'),
            type: anyNamed('type'),
            identifier: anyNamed('identifier'),
            displayName: anyNamed('displayName'),
            handle: anyNamed('handle'),
            publicData: anyNamed('publicData'),
            contacts: anyNamed('contacts'),
            onPostForwardCreated: anyNamed('onPostForwardCreated'),
          ),
        ).thenThrow(InvitationWrongException(description: description));

        final res =
            await buildQaController(
              qaEnv: qaEnv,
              userRepo: userRepo,
              contactRepo: contactRepo,
            ).testLogin(
              qaRequest(
                '{"email":"u@test.tentura.local","inviteCode":"Iused"}',
              ),
            );

        expect(res.statusCode, 409);
        final body =
            jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        expect(body['error'], error);
      });
    }

    // #788 round 2: an unknown invite code (mistyped /invite/<code>) answers
    // 409 invite_invalid, and the typed reason wins over the description text.
    for (final (exception, error) in [
      (
        const InvitationWrongException(description: 'Invitation not found'),
        'invite_invalid',
      ),
      (
        const InvitationWrongException(
          description: 'gone',
          reason: InvitationWrongReason.expired,
        ),
        'invite_expired',
      ),
      (
        const InvitationWrongException(
          description: 'taken',
          reason: InvitationWrongReason.used,
        ),
        'invite_used',
      ),
    ]) {
      test(
        'new account on ${exception.description} answers 409 $error',
        () async {
          final qaEnv = Env(
            environment: Environment.test,
            publicOrigin: 'https://dev.tentura.io',
            qaSimpleLoginMode: true,
            isNeedInvite: true,
          );
          final userRepo = MockUserRepositoryPort();
          final contactRepo = MockVerifiedContactRepositoryPort();
          when(
            userRepo.getByCredential(
              type: anyNamed('type'),
              identifier: anyNamed('identifier'),
            ),
          ).thenThrow(const IdNotFoundException());
          when(
            contactRepo.findAccountIdsByContacts(any),
          ).thenAnswer((_) async => {});
          when(
            userRepo.createInvitedWithCredential(
              invitationId: anyNamed('invitationId'),
              type: anyNamed('type'),
              identifier: anyNamed('identifier'),
              displayName: anyNamed('displayName'),
              handle: anyNamed('handle'),
              publicData: anyNamed('publicData'),
              contacts: anyNamed('contacts'),
              onPostForwardCreated: anyNamed('onPostForwardCreated'),
            ),
          ).thenThrow(exception);

          final res =
              await buildQaController(
                qaEnv: qaEnv,
                userRepo: userRepo,
                contactRepo: contactRepo,
              ).testLogin(
                qaRequest(
                  '{"email":"u@test.tentura.local","inviteCode":"I000000000000"}',
                ),
              );

          expect(res.statusCode, 409);
          final body =
              jsonDecode(await res.readAsString()) as Map<String, dynamic>;
          expect(body['error'], error);
        },
      );
    }
  });
}
