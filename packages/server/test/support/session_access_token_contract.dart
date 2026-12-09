import 'package:tentura_server/domain/entity/jwt_entity.dart';

/// A missing getter reports an absent value, distinct from a session ID and
/// from the empty string expected for tokens minted without a session.
String? jwtSessionId(JwtEntity jwt) {
  try {
    return (jwt as dynamic).sessionId as String;
    // The baseline has no getter, so the matcher needs an absent value.
    // ignore: avoid_catching_errors
  } on NoSuchMethodError {
    return null;
  }
}
