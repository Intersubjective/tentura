import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';

final agentClientTestOrigin = Uri.parse('https://tentura.test');

Future<Connection> setUpAgentClientDatabase(
  DisposablePgTarget target, {
  bool? agentApiEnabled = true,
}) async {
  final session = await setUpDisposablePgWriter(target: target);
  final previousWarning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  addTearDown(() async {
    try {
      await getIt.reset();
    } finally {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      await tearDownDisposablePgWriter(session: session);
    }
  });
  final db = target.databaseEnv;
  await configureDependencies(
    Env(
      environment: Environment.dev,
      agentApiEnabled: agentApiEnabled,
      serverUri: agentClientTestOrigin,
      publicOrigin: agentClientTestOrigin.origin,
      publicKey: Env.kJwtPublicKey,
      privateKey: Env.kJwtPrivateKey,
      pgHost: db.pgHost,
      pgPort: db.pgPort,
      pgDatabase: db.pgDatabase,
      pgUsername: db.pgUsername,
      pgPassword: db.pgPassword,
      genealogyNodeKeySecret: 'agent-client-test',
      isDebugModeOn: false,
      printEnv: false,
      sentryDsn: '',
    ),
  );
  return session.writer;
}
