import 'package:tentura_server/data/database/migration/_migrations.dart';

// Test fixture mapping, not required implementation names. Once the migration
// exists, point this mapping at its actual schema. Keep the application API
// adaptation separate (in _dashboardFor); these probes exercise PostgreSQL
// constraints, timestamps and indexes directly.
const dashboardSchema = 'public';
const dashboardActivationTable = 'dashboard_activation';
const dashboardActivationViewerColumn = 'viewer_id';
const dashboardActivationTimeColumn = 'activated_at';
const dashboardEventReadTable = 'dashboard_event_read';
const dashboardMarkViewerColumn = 'viewer_id';
const dashboardMarkRequestColumn = 'beacon_id';
const dashboardMarkEventKeyColumn = 'event_key';
const dashboardMarkOperationColumn = 'operation_id';
const dashboardMarkTimeColumn = 'read_at';

// The provisional encoded key contains Request, type, and optional transition
// time. For a composite identity, list its columns and adapt the FK fixture.
const dashboardEventIdentityColumns = {dashboardMarkEventKeyColumn};
const dashboardInsertMarkFixtureSql =
    '''
INSERT INTO $dashboardSchema.$dashboardEventReadTable (
  $dashboardMarkViewerColumn, $dashboardMarkRequestColumn,
  $dashboardMarkEventKeyColumn, $dashboardMarkOperationColumn, $dashboardMarkTimeColumn
)
VALUES (@viewer, @beacon, @key, 'database-fk-probe', @at)
''';

String dashboardFixtureEventKey(String request, String type, DateTime? at) =>
    at == null
    ? '$request:$type'
    : '$request:$type:${at.microsecondsSinceEpoch}';

const dashboardStorageTables = {
  dashboardActivationTable,
  dashboardEventReadTable,
};

/// Count only Dashboard migrations: other append-only migrations may land first.
Map<String, Set<String>> dashboardStorageMigrations() {
  final createTable = RegExp(
    r'\bCREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?(?:"?(\w+)"?\.)?"?(\w+)',
    caseSensitive: false,
  );
  return {
    for (final migration in migrationsForTesting)
      migration.version: {
        for (final sql in migration.statements)
          for (final match in createTable.allMatches(sql))
            if ((match[1] ?? 'public') == dashboardSchema &&
                dashboardStorageTables.contains(match[2]))
              match[2]!,
      },
  }..removeWhere((_, tables) => tables.isEmpty);
}

typedef DashboardRelation = ({String schema, String name});

/// Snapshot DDL has its own inventory: activation and marks must still be
/// created together in the original migration. Include *all* relations in a
/// snapshot migration, even auxiliary tables not touched by the first read.
Map<String, Set<DashboardRelation>> dashboardSnapshotStorageMigrations() {
  final snapshot = RegExp(
    r'dashboard[^;]*(?:snapshot|selection)|(?:snapshot|selection)[^;]*dashboard',
    caseSensitive: false,
  );
  return _dashboardRelations(snapshot);
}

/// Only Dashboard targets are private; a migration can also alter public
/// relations or mention the Dashboard in a comment.
Map<String, Set<DashboardRelation>> dashboardPrivateStorageMigrations() =>
    _dashboardRelations(
      RegExp('dashboard', caseSensitive: false),
      dashboardOnly: true,
    );

Map<String, Set<DashboardRelation>> _dashboardRelations(
  RegExp feature, {
  bool dashboardOnly = false,
}) {
  final ddl = RegExp(
    r'\b(?:CREATE\s+(?:UNLOGGED\s+)?|ALTER\s+)TABLE\s+(?:IF\s+(?:NOT\s+)?EXISTS\s+)?(?:ONLY\s+)?(?:"?(\w+)"?\.)?"?(\w+)',
    caseSensitive: false,
  );
  return {
    for (final migration in migrationsForTesting)
      if (feature.hasMatch(migration.statements.join('\n')))
        migration.version: {
          for (final sql in migration.statements)
            for (final match in ddl.allMatches(sql))
              if (!dashboardOnly ||
                  match[2]!.toLowerCase().startsWith('dashboard'))
                (schema: match[1] ?? 'public', name: match[2]!),
        },
  }..removeWhere((_, tables) => tables.isEmpty);
}
