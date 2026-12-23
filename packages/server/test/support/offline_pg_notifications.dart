import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/service/pg_notification_connection.dart';

/// Lets the DI graph boot without Postgres: its only eager connection is the
/// LISTEN one. Call before `configureTestDependencies`, and afterwards reset
/// `getIt` and its `skipDoubleRegistration`.
void registerOfflinePgNotifications() {
  // The graph holds several handles on one unopened pool.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  getIt
    ..skipDoubleRegistration = true
    ..registerSingleton<PgNotificationConnector>(
      const _OfflinePgNotificationConnector(),
    );
}

/// Opens LISTEN connections that never deliver anything and need no server.
final class _OfflinePgNotificationConnector implements PgNotificationConnector {
  const _OfflinePgNotificationConnector();

  @override
  Future<PgNotificationConnection> open(
    Endpoint endpoint, {
    required ConnectionSettings settings,
  }) async => _OfflinePgNotificationConnection();
}

final class _OfflinePgNotificationConnection
    implements PgNotificationConnection {
  final _channel = StreamController<String>.broadcast();

  @override
  Stream<String> channel(String name) => _channel.stream;

  @override
  Future<void> listen(String channel) async {}

  @override
  Future<void> notify(String channel, String payload) async {}

  @override
  Future<void> close() => _channel.close();
}
