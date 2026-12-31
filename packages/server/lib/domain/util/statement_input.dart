import 'package:tentura_server/domain/exception.dart';

/// IDs and retry keys are opaque, but NUL is not representable in stored text.
/// Reject rather than strip it: two distinct IDs must never become aliases.
String checkedStatementId(String value) {
  if (value.contains('\u0000')) throw const IdWrongException();
  return value;
}
