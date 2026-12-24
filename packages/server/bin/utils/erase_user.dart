import 'dart:io';

import 'package:injectable/injectable.dart' show Environment;

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart';
import 'package:tentura_server/data/repository/user_erasure_repository.dart';
import 'package:tentura_server/domain/use_case/user_erasure_case.dart';
import 'package:tentura_server/env.dart';

Future<void> main(List<String> args) async {
  final (id, dryRun) = switch (args) {
    ['--user', final id] => (id.trim(), false),
    ['--user', final id, '--dry-run'] => (id.trim(), true),
    _ => ('', false),
  };
  if (id.isEmpty || id.startsWith('-')) {
    stderr.writeln(
      'Usage: dart run bin/utils/erase_user.dart --user USER_ID [--dry-run]',
    );
    exitCode = 64;
    return;
  }
  final target = Platform.environment['POSTGRES_DBNAME']?.trim();
  if (target == null || target.isEmpty) {
    stderr.writeln('Set POSTGRES_DBNAME to the database to operate on.');
    exitCode = 64;
    return;
  }

  final database = TenturaDb(
    Env(
      environment: Environment.test,
      pgDatabase: target,
      printEnv: false,
      isDebugModeOn: false,
    ),
  );
  final preview = await UserErasureRepository(
    database,
  ).preview(userId: id).whenComplete(database.close);
  if (preview == null) {
    stdout.writeln('No matching account eligible for erasure.');
    return;
  }
  if (dryRun) {
    stdout.writeln(
      'dry-run user=$id owned_beacons=${preview.ownedBeacons} '
      'child_commands=${preview.childCommands} '
      'room_attachments=${preview.roomAttachments} uploaded_images=${preview.images}',
    );
    return;
  }

  // Keep the command's result on stdout and database diagnostics on stderr.
  driftRuntimeOptions.debugPrint = stderr.writeln;
  final env = Env(
    environment: resolveServerEnvironment(Platform.environment['ENVIRONMENT']),
    // The erasure uses the production bindings but never starts an HTTP server.
    serverUri: kServerName.isEmpty ? Uri.parse('http://localhost:2080') : null,
    pgDatabase: target,
    printEnv: false,
    isDebugModeOn: false,
  );
  try {
    final dependencies = await configureDependencies(env);
    await dependencies<AccountErasureCase>().deleteById(id: id);
  } finally {
    await getIt.reset();
  }
  stdout.writeln('erasure user=$id');
}
