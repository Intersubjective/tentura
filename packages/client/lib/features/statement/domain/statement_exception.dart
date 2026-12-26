import 'package:tentura_root/domain/entity/localizable.dart';

/// The linked Request is not, or no longer, one that the author and the
/// subject share. Nothing was saved.
final class StatementLinkRefusedException implements Exception {
  const StatementLinkRefusedException();

  /// The server's general code for invalid input.
  static const code = '1001';
}

/// The statement to take down is no longer there. Nothing was changed.
final class StatementGoneException implements Exception {
  const StatementGoneException();

  /// The server's general code for something that does not exist.
  static const code = '1002';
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
