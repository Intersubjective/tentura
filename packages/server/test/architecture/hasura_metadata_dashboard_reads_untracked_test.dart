@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../support/dashboard_read_storage_contract.dart';

void main() {
  test('Hasura exposes none of the registered Dashboard read storage', () {
    final dump =
        jsonDecode(
              File('../../hasura/metadata.json').readAsStringSync(),
            )
            as Map<String, dynamic>;
    final metadata = dump['metadata'] as Map<String, dynamic>;
    final tracked = {
      for (final source
          in (metadata['sources'] as List).cast<Map<String, dynamic>>())
        for (final entry
            in (source['tables'] as List).cast<Map<String, dynamic>>())
          (
            schema:
                (entry['table'] as Map<String, dynamic>)['schema'] as String?,
            name: (entry['table'] as Map<String, dynamic>)['name'] as String?,
          ),
    };
    final created = dashboardStorageMigrations().values
        .expand((e) => e)
        .toSet();
    expect(
      created,
      dashboardStorageTables,
      reason: 'Dashboard storage is not registered yet',
    );
    expect(
      tracked.intersection({
        for (final name in created) (schema: dashboardSchema, name: name),
      }),
      isEmpty,
    );
  });
}
