@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../support/dashboard_read_storage_contract.dart';

void main() {
  test('Hasura exposes none of the registered Dashboard read storage', () {
    final tracked = _trackedTables();
    final created = dashboardStorageMigrations().values
        .expand((e) => e)
        .toSet();
    expect(
      created,
      dashboardStorageTables,
      reason: 'Dashboard storage is not registered yet',
    );
    final private = dashboardPrivateStorageMigrations();
    for (final migration in private.entries) {
      expect(
        migration.value.where(tracked.contains),
        isEmpty,
        reason: 'Hasura must not expose Dashboard state from ${migration.key}',
      );
    }
    expect(
      tracked.intersection({
        for (final name in created) (schema: dashboardSchema, name: name),
      }),
      isEmpty,
    );
  });

  test(
    'Dashboard snapshot storage stays private in every registered migration',
    () {
      final migrations = dashboardSnapshotStorageMigrations();
      expect(
        migrations,
        isNotEmpty,
        reason: 'Missing Dashboard snapshot storage migration',
      );
      final tracked = _trackedTables();
      for (final migration in migrations.entries) {
        expect(int.parse(migration.key), greaterThan(437));
        expect(
          migration.value.where(tracked.contains),
          isEmpty,
          reason:
              'Hasura must not expose snapshot storage from ${migration.key}',
        );
      }
    },
  );
}

Set<({String? schema, String? name})> _trackedTables() {
  final dump =
      jsonDecode(
            File('../../hasura/metadata.json').readAsStringSync(),
          )
          as Map<String, dynamic>;
  final metadata = dump['metadata'] as Map<String, dynamic>;
  return {
    for (final source
        in (metadata['sources'] as List).cast<Map<String, dynamic>>())
      for (final entry
          in (source['tables'] as List).cast<Map<String, dynamic>>())
        (
          schema: (entry['table'] as Map<String, dynamic>)['schema'] as String?,
          name: (entry['table'] as Map<String, dynamic>)['name'] as String?,
        ),
  };
}
