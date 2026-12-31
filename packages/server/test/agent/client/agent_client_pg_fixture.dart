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
  String? lastInclusiveVersion,
  Uri? serverUri,
  bool? agentApiEnabled = true,
  bool? isNeedInvite,
  int? maxConnectionCount,
  int? factCopyRateMax,
  bool captureOutgoingEmail = false,
  String? googleClientId,
  String? googleClientSecret,
  String? telegramLoginClientId,
  String? telegramLoginClientSecret,
  bool? oauthPreloadEnabled,
  String? contactMatchHmacKeys,
}) async {
  final session = await setUpDisposablePgWriter(
    target: target,
    lastInclusiveVersion: lastInclusiveVersion,
  );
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
  await configureAgentClientTestDependencies(
    target.databaseEnv,
    serverUri: serverUri,
    agentApiEnabled: agentApiEnabled,
    isNeedInvite: isNeedInvite,
    maxConnectionCount: maxConnectionCount,
    factCopyRateMax: factCopyRateMax,
    captureOutgoingEmail: captureOutgoingEmail,
    googleClientId: googleClientId,
    googleClientSecret: googleClientSecret,
    telegramLoginClientId: telegramLoginClientId,
    telegramLoginClientSecret: telegramLoginClientSecret,
    oauthPreloadEnabled: oauthPreloadEnabled,
    contactMatchHmacKeys: contactMatchHmacKeys,
  );
  return session.writer;
}

Future<void> configureAgentClientTestDependencies(
  Env db, {
  Uri? serverUri,
  bool? agentApiEnabled = true,
  bool? isNeedInvite,
  int? maxConnectionCount,
  int? factCopyRateMax,
  bool captureOutgoingEmail = false,
  String? googleClientId,
  String? googleClientSecret,
  String? telegramLoginClientId,
  String? telegramLoginClientSecret,
  bool? oauthPreloadEnabled,
  String? contactMatchHmacKeys,
}) async {
  final uri = serverUri ?? agentClientTestOrigin;
  await configureDependencies(
    Env(
      environment: Environment.dev,
      agentApiEnabled: agentApiEnabled,
      serverUri: uri,
      publicOrigin: uri.origin,
      publicKey: Env.kJwtPublicKey,
      privateKey: Env.kJwtPrivateKey,
      pgHost: db.pgHost,
      pgPort: db.pgPort,
      pgDatabase: db.pgDatabase,
      pgUsername: db.pgUsername,
      pgPassword: db.pgPassword,
      genealogyNodeKeySecret: 'agent-client-test',
      contactMatchHmacKeys: contactMatchHmacKeys,
      isNeedInvite: isNeedInvite,
      maxConnectionCount: maxConnectionCount ?? testPoolSizeOverride(),
      factCopyRateMax: factCopyRateMax,
      constellationDbMaxConcurrent: db.constellationDbMaxConcurrent,
      googleClientId: googleClientId,
      googleClientSecret: googleClientSecret,
      telegramLoginClientId: telegramLoginClientId,
      telegramLoginClientSecret: telegramLoginClientSecret,
      oauthPreloadEnabled: oauthPreloadEnabled,
      resendApiKey: captureOutgoingEmail ? 'test-resend-key' : null,
      resendFromEmail: captureOutgoingEmail
          ? 'Tentura <auth@tentura.test>'
          : null,
      emailDebugSinkDir: captureOutgoingEmail ? '' : null,
      suppressTestDomainEmails: captureOutgoingEmail ? false : null,
      qaAuthEnabled: captureOutgoingEmail ? false : null,
      isDebugModeOn: false,
      printEnv: false,
      sentryDsn: '',
    ),
  );
}
