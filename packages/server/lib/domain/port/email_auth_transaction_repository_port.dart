import 'package:tentura_server/domain/entity/email_auth_peek.dart';
import 'package:tentura_server/domain/entity/email_auth_transaction_entity.dart';

/// Read-only peek of a magic-link token row.
typedef EmailAuthTokenPeekRow = ({
  EmailAuthTokenStatus status,
  EmailAuthTransactionEntity? tx,
});

abstract class EmailAuthTransactionRepositoryPort {
  /// Persists a new transaction; returns the opaque plaintext token (once).
  /// [linkAccountId] is set for Settings link mode (attach to that account).
  Future<String> create({
    required String normalizedEmail,
    required Duration expiresIn,
    required String userAgentHash,
    required String ipHash,
    String? inviteCode,
    String? linkAccountId,
    String? transactionId,
  });

  /// Read-only token lookup; never mutates the row.
  Future<EmailAuthTokenPeekRow> peekByToken(String plaintextToken);

  /// Atomically marks the token consumed; null if missing, expired, or reused.
  Future<EmailAuthTransactionEntity?> consumeByToken(String plaintextToken);

  Future<int> countRecentByEmail({
    required String normalizedEmail,
    required Duration window,
  });

  Future<int> countRecentByIpHash({
    required String ipHash,
    required Duration window,
  });

  Future<int> countRecentByInviteCode({
    required String inviteCode,
    required Duration window,
  });
}

typedef OAuthEmailCodeHash = ({String tx, String hash});

abstract interface class TransactionalEmailAuthRepositoryPort
    implements EmailAuthTransactionRepositoryPort {
  /// Reads and locks the magic-link row until the caller's transaction ends.
  Future<EmailAuthTokenPeekRow> lockByToken(String plaintextToken);

  /// Binds the new email row and extends the live OAuth transaction to cover
  /// its lifetime. Both writes join the caller's transaction.
  Future<bool> bindCode({
    required String emailTransactionId,
    required OAuthEmailCodeHash continuation,
  });

  /// Records a wrong attempt or consumes a matching code. A rejection commits
  /// its attempt count, while a successful claim shares the login transaction.
  Future<EmailAuthTransactionEntity?> consumeByCode({
    required String emailTransactionId,
    required OAuthEmailCodeHash continuation,
  });
}
