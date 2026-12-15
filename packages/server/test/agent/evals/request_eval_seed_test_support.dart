import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

Future<String> seedEvalOwner(Env database, String scenario) async {
  final result = await Process.run(
    'timeout',
    [
      '--kill-after=2s',
      '20s',
      Platform.resolvedExecutable,
      'run',
      'tool/agent_evals',
      '--seed-$scenario',
    ],
    environment: {
      'POSTGRES_HOST': database.pgHost,
      'POSTGRES_PORT': '${database.pgPort}',
      'POSTGRES_DBNAME': database.pgDatabase,
      'POSTGRES_USERNAME': database.pgUsername,
      'POSTGRES_PASSWORD': database.pgPassword,
    },
  );
  expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  final owner = (result.stdout as String).trim();
  expect(owner, matches(r'^U\S+$'), reason: 'Print the seeded owner ID');
  return owner;
}

Future<Set<String>> accountIds(Connection db) async => {
  for (final row in await db.execute('SELECT id FROM public."user"'))
    row.single! as String,
};
