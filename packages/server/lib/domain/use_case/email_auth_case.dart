import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/asserted_contact.dart';
import 'package:tentura_server/domain/entity/email_auth_peek.dart';
import 'package:tentura_server/domain/entity/email_auth_transaction_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/email_auth_transaction_repository_port.dart';
import 'package:tentura_server/domain/port/email_sender_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';
import 'package:tentura_server/domain/util/email_auth_util.dart';

import '_use_case_base.dart';

@Injectable(order: 2)
final class EmailAuthCase extends UseCaseBase {
  EmailAuthCase(
    this._transactionRepository,
    this._emailSender,
    this._credentialAuthCase,
    this._userRepository,
    this._sessionCase, {
    required super.env,
    required super.logger,
    this._unitOfWork,
  });

  final EmailAuthTransactionRepositoryPort _transactionRepository;
  final EmailSenderPort _emailSender;
  final CredentialAuthCase _credentialAuthCase;
  final UserRepositoryPort _userRepository;
  final SessionCase _sessionCase;
  final MutatingUnitOfWorkPort? _unitOfWork;

  static String hashFingerprint(String value) =>
      sha256.convert(utf8.encode(value)).toString();

  /// Sends a magic link when rate limits allow. Always completes without throwing
  /// for accepted email format (enumeration-safe at the controller).
  Future<EmailAuthStartResult> start({
    required String email,
    required String ipFingerprint,
    required String userAgentFingerprint,
    String? inviteCode,
    String? requestId,
    String? linkAccountId,
    String? attemptId,
    String? oauthTxId,
  }) async {
    final correlationId = attemptId ?? EmailAuthTransactionEntity.newId;
    final isLink = linkAccountId != null && linkAccountId.isNotEmpty;
    if (oauthTxId != null && isLink) {
      throw ArgumentError('An OAuth email must be for sign-in');
    }
    final normalized = normalizeAuthEmail(email);
    if (!isValidAuthEmailFormat(normalized)) {
      return EmailAuthStartResult(
        correlationId: correlationId,
        outcome: EmailAuthStartOutcome.invalidFormat,
      );
    }
    if (!await _withinRateLimits(
      normalizedEmail: normalized,
      inviteCode: inviteCode,
      ipHash: hashFingerprint(ipFingerprint),
    )) {
      logger.info('email auth start rate-limited');
      return EmailAuthStartResult(
        correlationId: correlationId,
        outcome: EmailAuthStartOutcome.rateLimited,
      );
    }
    if (!env.isEmailAuthConfigured) {
      logger.warning('email auth start skipped: Resend not configured');
      return EmailAuthStartResult(
        correlationId: correlationId,
        outcome: EmailAuthStartOutcome.mailUnconfigured,
      );
    }

    if (!isLink &&
        (inviteCode == null || inviteCode.isEmpty) &&
        env.isNeedInvite) {
      final registered = await _credentialAuthCase.emailIsRegistered(
        normalized,
      );
      if (!registered) {
        logger.info(
          'email auth start skipped: unregistered email, invite required',
        );
        return EmailAuthStartResult(
          correlationId: correlationId,
          outcome: EmailAuthStartOutcome.inviteRequiredSkip,
        );
      }
    }

    try {
      Future<String> create() => _transactionRepository.create(
        normalizedEmail: normalized,
        inviteCode: inviteCode,
        linkAccountId: linkAccountId,
        expiresIn: env.emailAuthTtl,
        userAgentHash: hashFingerprint(userAgentFingerprint),
        ipHash: hashFingerprint(ipFingerprint),
        transactionId: correlationId,
      );
      final continuation = oauthTxId == null
          ? null
          : (
              tx: oauthTxId,
              code: Random.secure().nextInt(1000000).toString().padLeft(6, '0'),
            );
      final token = continuation == null
          ? await create()
          : await _inEmailTransaction(() async {
              final repository = _oauthRepository;
              final token = await create();
              final bound = await repository.bindCode(
                emailTransactionId: correlationId,
                continuation: (
                  tx: continuation.tx,
                  hash: _hashCode(correlationId, continuation.code),
                ),
              );
              if (!bound) throw const EmailAuthTokenMissingException();
              return token;
            });
      final verifyUrl = Uri.parse(env.publicOrigin).replace(
        path: '/auth/email/verify',
        queryParameters: {'t': requestId == null ? token : '$token.$requestId'},
      );
      await _emailSender.sendEmailSignIn(
        to: normalized,
        verifyUrl: verifyUrl.toString(),
        code: continuation?.code,
      );
      return EmailAuthStartResult(
        correlationId: correlationId,
        outcome: EmailAuthStartOutcome.sent,
      );
    } on EmailAuthTokenMissingException {
      return EmailAuthStartResult(
        correlationId: correlationId,
        outcome: EmailAuthStartOutcome.unexpectedError,
      );
    } catch (e, st) {
      logger.severe('email auth start sender failed', e, st);
      return EmailAuthStartResult(
        correlationId: correlationId,
        outcome: EmailAuthStartOutcome.unexpectedError,
      );
    }
  }

  /// Read-only token status for the confirmation page (never consumes).
  Future<EmailAuthPeek> peek(String plaintextToken) async {
    final row = await _transactionRepository.peekByToken(plaintextToken);
    return EmailAuthPeek.fromTransaction(status: row.status, tx: row.tx);
  }

  /// Confirms a magic link. Sign-in claims the token before creating a session.
  Future<EmailAuthConfirmOutcome> confirm(String plaintextToken) =>
      _inEmailTransaction(() => _confirm(plaintextToken));

  Future<EmailAuthConfirmOutcome> _confirm(String plaintextToken) async {
    final repository = _transactionRepository;
    final peekRow = await (repository is TransactionalEmailAuthRepositoryPort
        ? repository.lockByToken(plaintextToken)
        : repository.peekByToken(plaintextToken));
    _throwForStatus(peekRow.status);
    final tx = peekRow.tx;
    if (tx == null) throw const EmailAuthTokenMissingException();

    Future<void> claimToken() async {
      if (await repository.consumeByToken(plaintextToken) == null) {
        _throwForStatus((await repository.peekByToken(plaintextToken)).status);
        throw const EmailAuthTokenMissingException();
      }
    }

    final linkAccountId = tx.linkAccountId;
    if (linkAccountId != null && linkAccountId.isNotEmpty) {
      final emailContact = AssertedContact.email(
        rawEmail: tx.normalizedEmail,
        authoritative: true,
      )!;
      await _userRepository.linkCredentialToAccountStrict(
        accountId: linkAccountId,
        type: CredentialType.emailOtp,
        identifier: tx.normalizedEmail,
        contacts: [emailContact],
      );
      await claimToken();
      return const EmailAuthLinkConfirmed();
    }

    return _loginFromTransaction(tx, claimToken: claimToken);
  }

  Future<EmailAuthLoginConfirmed?> confirmCode({
    required String oauthTxId,
    required String emailTransactionId,
    required String code,
  }) => _inEmailTransaction(() async {
    final claimed = await _oauthRepository.consumeByCode(
      emailTransactionId: emailTransactionId,
      continuation: (tx: oauthTxId, hash: _hashCode(emailTransactionId, code)),
    );
    return claimed == null ? null : _loginFromTransaction(claimed);
  });

  TransactionalEmailAuthRepositoryPort get _oauthRepository {
    final repository = _transactionRepository;
    if (repository is! TransactionalEmailAuthRepositoryPort) {
      throw StateError('The email repository does not support OAuth sign-in');
    }
    return repository;
  }

  Future<T> _inEmailTransaction<T>(Future<T> Function() action) =>
      _unitOfWork?.run(action: action) ??
      (_transactionRepository is TransactionalEmailAuthRepositoryPort
          ? throw StateError('Email authentication requires a unit of work')
          : action());

  String _hashCode(String id, String code) => Hmac(
    sha256,
    env.privateKey.seed,
  ).convert(utf8.encode('oauth-email-code:$id:$code')).toString();

  Future<EmailAuthLoginConfirmed> _loginFromTransaction(
    EmailAuthTransactionEntity tx, {
    Future<void> Function()? claimToken,
  }) => _mintLoginSession(
    normalizedEmail: tx.normalizedEmail,
    inviteCode: tx.inviteCode,
    oauthTxId: tx.oauthTxId,
    claimToken: claimToken,
  );

  /// QA-only immediate sign-in (controller must gate env + domain).
  Future<EmailAuthLoginConfirmed> qaTestLogin({
    required String normalizedEmail,
    String? inviteCode,
  }) => _mintLoginSession(
    normalizedEmail: normalizedEmail,
    inviteCode: inviteCode,
    bypassInviteForNewAccount: true,
  );

  Future<EmailAuthLoginConfirmed> _mintLoginSession({
    required String normalizedEmail,
    String? inviteCode,
    String? oauthTxId,
    bool bypassInviteForNewAccount = false,
    Future<void> Function()? claimToken,
  }) async {
    final emailContact = AssertedContact.email(
      rawEmail: normalizedEmail,
      authoritative: true,
    )!;

    var requestLapsed = false;
    final resolved = await _credentialAuthCase.resolveOrCreate(
      type: CredentialType.emailOtp,
      identifier: normalizedEmail,
      displayName: kNewMemberDisplayName,
      inviteId: inviteCode,
      assertedContacts: [emailContact],
      bypassInviteForNewAccount: bypassInviteForNewAccount,
      onRequestLapsed: () => requestLapsed = true,
    );
    // Removed since the account was resolved: there is nothing to sign in with.
    final credentialId =
        await _userRepository.findCredentialId(
          type: CredentialType.emailOtp,
          identifier: normalizedEmail,
        ) ??
        (throw const IdNotFoundException());
    if (claimToken != null) await claimToken();
    final sessionToken = await _sessionCase.createSession(
      accountId: resolved.accountId,
      credentialId: credentialId,
    );
    return EmailAuthLoginConfirmed(
      sessionToken: sessionToken,
      inviteCode: inviteCode,
      oauthTxId: oauthTxId,
      requestLapsed: resolved.isNewAccount ? requestLapsed : null,
    );
  }

  void _throwForStatus(EmailAuthTokenStatus status) {
    switch (status) {
      case EmailAuthTokenStatus.valid:
        return;
      case EmailAuthTokenStatus.expired:
        throw const EmailAuthTokenExpiredException();
      case EmailAuthTokenStatus.consumed:
        throw const EmailAuthTokenAlreadyUsedException();
      case EmailAuthTokenStatus.missing:
        throw const EmailAuthTokenMissingException();
    }
  }

  Future<bool> _withinRateLimits({
    required String normalizedEmail,
    required String ipHash,
    String? inviteCode,
  }) async {
    final window = env.emailAuthRateLimitWindow;
    if (await _transactionRepository.countRecentByEmail(
          normalizedEmail: normalizedEmail,
          window: window,
        ) >=
        env.emailAuthMaxPerEmail) {
      return false;
    }
    if (await _transactionRepository.countRecentByIpHash(
          ipHash: ipHash,
          window: window,
        ) >=
        env.emailAuthMaxPerIp) {
      return false;
    }
    if (inviteCode != null &&
        inviteCode.isNotEmpty &&
        await _transactionRepository.countRecentByInviteCode(
              inviteCode: inviteCode,
              window: window,
            ) >=
            env.emailAuthMaxPerInvite) {
      return false;
    }
    return true;
  }
}
