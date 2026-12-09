import '../entity/jwt_entity.dart';

final class AccessJwtRevocationCheck {
  const AccessJwtRevocationCheck(this.isActive);

  const AccessJwtRevocationCheck.unavailable() : this(_unavailable);

  final Future<bool> Function(JwtEntity) isActive;

  static Future<bool> _unavailable(JwtEntity _) async => false;
}
