@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'package:tentura_server/data/database/migration/_migrations.dart';

void main() {
  test(
    'reservation storage appends to the published migration history',
    () async {
      final result = await Process.run('bash', [
        '../../scripts/test_check_access_plan_migration_scope.sh',
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    },
  );

  test('reservation upgrade changes only private reservation storage', () {
    // Inspect the SQL migrant actually executes, including interpolated SQL.
    // The PostgreSQL suite separately verifies effective ACLs and Hasura.
    final migration = migrationsForTesting.singleWhere(
      (m) => m.statements.any(
        (sql) => sql.contains('CREATE TABLE public.statement_reservation ('),
      ),
    );
    final statements = migration.statements.map(
      (sql) => sql.trim().replaceAll(RegExp(r'\s+'), ' '),
    );
    expect(
      statements,
      orderedEquals([
        matches(r'^CREATE TABLE public\.statement_reservation \([^;]+\)$'),
        matches(
          r'^CREATE INDEX \w+ ON public\.statement_reservation \(author_id, created_at\)$',
        ),
        'REVOKE ALL ON public.statement_reservation FROM PUBLIC',
      ]),
    );
  });
}
