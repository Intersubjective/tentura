/// Writes the client's list of operations that go straight to Tentura V2,
/// derived from the client's `.graphql` documents and the server schema.
/// Needs generated server code (build_runner), but no database.
///
/// Run from packages/server:
///   dart run tool/generate_client_direct_operations.dart
///
/// `test/api/controllers/graphql/client_direct_operations_test.dart` fails
/// when the committed file is stale.
library;

import 'dart:io';

import 'package:tentura_server/api/controllers/graphql/mutation/_mutations_all.dart';
import 'package:tentura_server/api/controllers/graphql/query/_queries_all.dart';

import '../test/support/client_direct_operations.dart';
import '../test/support/offline_pg_notifications.dart';
import '../test/support/smoke_env.dart';
import '../test/support/test_di.dart';

Future<void> main() async {
  registerOfflinePgNotifications();
  await configureTestDependencies(smokeTestEnv());
  final names = ClientDocuments.read(
    Directory('../client/lib'),
  ).direct(queries: queriesAll, mutations: mutationsAll);
  File(
    kClientDirectOperationsPath,
  ).writeAsStringSync(renderClientDirectOperations(names));
  stdout.writeln('$kClientDirectOperationsPath: ${names.length} operations');
  // The DI graph keeps timers alive.
  exit(0);
}
