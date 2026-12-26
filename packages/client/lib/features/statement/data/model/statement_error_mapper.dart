import '../../domain/statement_exception.dart';

/// Throws the typed statement failure for a recognized GraphQL error [code].
/// Returns normally for any other code so the caller can fall through to
/// generic mapping.
void throwIfStatementError(int? code) {
  if (code == StatementRevisionStaleException.codeNumber) {
    throw const StatementRevisionStaleException();
  }
}
