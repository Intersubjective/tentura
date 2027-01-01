import 'package:tentura_root/domain/entity/localizable.dart';

import 'package:tentura/domain/exception/generic_exception.dart';

/// Submissions and edits share a daily and (for peers) per-pair quota.
final class StatementLimitReachedException implements Exception {
  const StatementLimitReachedException();

  static const code = '1005';
}

/// The linked Request is not, or no longer, one that the author and the
/// subject share. Nothing was saved.
final class StatementLinkRefusedException implements Exception {
  const StatementLinkRefusedException();

  /// The server's general code for invalid input.
  static const code = '1001';
}

/// The statement, or the feedback card, is no longer there for this account.
/// Nothing was changed.
final class StatementGoneException implements Exception {
  const StatementGoneException();

  /// The server's general code for something that does not exist.
  static const code = '1002';
}

/// The answer of [call], or [StatementGoneException] when the server says that
/// what it is about does not exist.
Future<T> orStatementGone<T>(Future<T> call) async {
  try {
    return await call;
  } on RemoteApiException catch (error, stackTrace) {
    if (error.code != StatementGoneException.code) rethrow;
    Error.throwWithStackTrace(const StatementGoneException(), stackTrace);
  }
}

/// The revision a decision, edit or publication was based on is no longer the
/// current one. Nothing was saved.
final class StatementRevisionStaleException extends LocalizableException {
  const StatementRevisionStaleException();

  static const codeNumber = 1008;

  @override
  String get toEn => 'This statement has changed. Check the current wording.';

  @override
  String get toRu => 'Этот текст изменился. Проверьте новую версию.';
}
