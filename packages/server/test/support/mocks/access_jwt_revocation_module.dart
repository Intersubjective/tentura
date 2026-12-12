import 'package:injectable/injectable.dart';
import 'package:tentura_server/domain/port/access_jwt_revocation_port.dart';

@module
abstract class TestAccessJwtRevocationModule {
  @Singleton(env: [Environment.test], order: 1)
  AccessJwtRevocationCheck get accessJwtRevocation =>
      const AccessJwtRevocationCheck.unavailable();
}
