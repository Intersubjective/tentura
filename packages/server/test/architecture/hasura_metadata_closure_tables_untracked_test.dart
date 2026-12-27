@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'package:tentura_server/data/database/migration/_migrations.dart';

import '../support/quiet_forwards_probe.dart';

/// Server-only tables (closure, author invites and quiet forwards):
/// Hasura must never track them.
void main() {
  group('Hasura metadata', () {
    late List<Map<String, dynamic>> tableEntries;

    setUp(() {
      final metadataFile = File(
        '${Directory.current.path}/../../hasura/metadata.json',
      );
      final metadata =
          jsonDecode(metadataFile.readAsStringSync()) as Map<String, dynamic>;
      final tables =
          (metadata['metadata'] as Map<String, dynamic>)['sources'][0]['tables']
              as List<dynamic>;
      tableEntries = tables.cast<Map<String, dynamic>>();
    });

    test('does not track any beacon_closure* table', () {
      final closureTracked = tableEntries.where((entry) {
        final name = (entry['table'] as Map<String, dynamic>)['name'] as String;
        return name.startsWith('beacon_closure');
      });
      expect(closureTracked, isEmpty);
    });

    test('does not track the author invite tables', () {
      final tracked = tableEntries.where((entry) {
        final name = (entry['table'] as Map<String, dynamic>)['name'] as String;
        return name == 'beacon_author_invite' || name == 'author_invite_edge';
      });
      expect(tracked, isEmpty);
    });

    test('does not track the quiet-forwards tables', () {
      final created = {
        for (final migration in migrationsForTesting)
          for (final statement in migration.statements)
            for (final match in RegExp(
              r'CREATE TABLE (?:IF NOT EXISTS )?(?:public\.)?"?(\w+)',
              caseSensitive: false,
            ).allMatches(statement))
              if (match[1]!.startsWith(QuietSpelling.tablePrefix)) match[1]!,
      };
      expect(
        created,
        isNotEmpty,
        reason: 'the schema keeps no quiet-forwards state yet',
      );
      final tracked = {
        for (final entry in tableEntries)
          (entry['table'] as Map<String, dynamic>)['name'] as String,
      };
      expect(tracked.intersection(created), isEmpty);
    });
  });
}
