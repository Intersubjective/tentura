import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'package:tentura_server/env.dart';

Future<List<String>> runCohortReport(Env database) async {
  final report = await Process.run(
    'timeout',
    [
      '--kill-after=2s',
      '40s',
      Platform.resolvedExecutable,
      'run',
      'tool/agent_cohort_metrics.dart',
    ],
    environment: {
      'ENVIRONMENT': 'test',
      'POSTGRES_HOST': database.pgHost,
      'POSTGRES_PORT': '${database.pgPort}',
      'POSTGRES_DBNAME': database.pgDatabase,
      'POSTGRES_USERNAME': database.pgUsername,
      'POSTGRES_PASSWORD': database.pgPassword,
    },
  );
  expect(report.exitCode, 0, reason: 'CLI stderr: ${report.stderr}');
  return const LineSplitter().convert(report.stdout as String);
}
