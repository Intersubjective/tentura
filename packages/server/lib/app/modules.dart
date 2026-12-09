import 'dart:math';

import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';

import '../data/database/tentura_db.dart';
import '../data/repository/access_jwt_revocation_repository.dart';
import '../domain/port/access_jwt_revocation_port.dart';
import '../domain/port/constellation_anchor_repository_port.dart';
import '../domain/port/people_tags_repository_port.dart';
import '../env.dart';

/// Closes the dedicated auth database when the DI container is disposed.
Future<void> disposeAuthDatabase(TenturaDb database) => database.close();

@module
abstract class RegisterModule {
  @Singleton(env: [Environment.dev, Environment.prod], order: 1)
  AccessJwtRevocationCheck accessJwtRevocation(
    @Named('auth') TenturaDb database,
    Env env,
  ) => AccessJwtRevocationCheck(
    AccessJwtRevocationRepository(database, env).isActive,
  );

  @Singleton(env: [Environment.test], order: 1)
  AccessJwtRevocationCheck get testAccessJwtRevocation =>
      const AccessJwtRevocationCheck.unavailable();

  @lazySingleton
  ConstellationAnchorRepositoryPort anchors(
    ScopedConstellationAnchorRepositoryPort repository,
  ) => repository;

  @Injectable(env: [Environment.dev, Environment.prod], order: 1)
  PeopleTagsRepositoryPort peopleTags(
    ScopedPeopleTagsRepositoryPort repository,
  ) => repository;

  @Named('auth')
  @Singleton(
    env: [Environment.dev, Environment.prod],
    dispose: disposeAuthDatabase,
  )
  TenturaDb authDatabase(Env env) => TenturaDb.auth(env);

  @singleton
  Logger get logger => Logger.root;

  @singleton
  Random get random => Random.secure();
}
