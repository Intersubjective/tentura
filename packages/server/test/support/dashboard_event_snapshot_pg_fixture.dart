// As in field_arrange_pg_fixture.dart, the new case isn't importable in the
// red baseline. Only the calls across that boundary are late bound.
// ignore_for_file: avoid_dynamic_calls

import 'package:postgres/postgres.dart' show Connection;
import 'package:test/test.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/dashboard_read_storage_port.dart';
import 'package:tentura_server/domain/request_context.dart';

import 'dashboard_event_source_pg_fixture.dart';
import 'dashboard_read_storage_contract.dart';
import 'field_events_pg_fixture.dart';

/// Test observations. Neither the collection types nor the record type
/// itself have to appear in the production API.
typedef SnapshotPage = ({
  List<DashboardRow> events,
  int totalUnread,
  int openNew,
  Set<String> unreadRequestIds,
  String? continuation,
  String? selection,
});

/// Resolve the same singleton as a server caller. Keep the case binding here,
/// not in the assertions. The V2 source returns unpaged rows and is not a
/// substitute for this read, even when there are fewer than 150 events.
SnapshotReader dashboardReader(Connection db) {
  final cases = getIt.findAll<Object>().where(
    (instance) =>
        instance.runtimeType.toString() == 'DashboardEventSnapshotCase',
  );
  expect(
    cases,
    isNotEmpty,
    reason: 'The server has no authenticated Dashboard snapshot use case',
  );
  return SnapshotReader(cases.single, db);
}

final class SnapshotReader {
  SnapshotReader(this._case, this.db);

  final dynamic _case;
  final Connection db;

  Future<SnapshotPage> page({
    String? viewer = fieldViewer,
    List<String> displayed = const [],
    String? after,
  }) => _as(viewer, () async {
    final dynamic result = await _case.readSnapshot(
      displayedRequestIds: displayed,
      continuation: after,
    );
    return (
      events: (result.events as Iterable<DashboardRow>).toList(),
      totalUnread: result.totalUnread as int,
      openNew: result.openNew as int,
      unreadRequestIds: (result.unreadRequestIds as Iterable<String>).toSet(),
      continuation: result.continuation as String?,
      selection: result.selection as String?,
    );
  });

  Future<List<String>> selection(
    String reference, {
    String? viewer = fieldViewer,
  }) => _as(viewer, () async {
    final identities =
        await _case.resolveSelection(reference)
            as Iterable<DashboardEventIdentity>;
    return [for (final event in identities) event.key];
  });

  late final storage = SnapshotStorage(
    db,
    limit: _case.policy.maxSnapshotsPerViewer as int,
    lifetime: _case.policy.lifetime as Duration,
    cleanUp: () => _as(fieldViewer, () async {
      await _case.cleanupExpiredSnapshots();
    }),
  );
}

Future<T> _as<T>(String? actor, Future<T> Function() action) async {
  final context = RequestContext(requestId: 'dashboard-snapshot')
    ..actor = actor;
  try {
    return await context.run(action);
  } finally {
    context.dispose();
  }
}

/// Observe physical retention independently of the read case: the resolver
/// hiding expired rows is not evidence that the rows were actually deleted.
/// Locate viewer-owned relations by FK rather than assuming a table name or
/// inventing a public endpoint for inspecting another viewer's private rows.
final class SnapshotStorage {
  SnapshotStorage(
    this.db, {
    required this.limit,
    required this.lifetime,
    required this.cleanUp,
  });

  final Connection db;
  final int limit;
  final Duration lifetime;
  final Future<void> Function() cleanUp;

  late final _relations = _viewerRelations();

  Future<Map<String, String>> _viewerRelations() async {
    final tables = dashboardSnapshotStorageMigrations().values
        .expand((e) => e)
        .toSet();
    final rows = await db.execute('''
SELECT n.nspname, t.relname, a.attname
FROM pg_constraint c
JOIN pg_class t ON t.oid = c.conrelid
JOIN pg_namespace n ON n.oid = t.relnamespace
JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = c.conkey[1]
WHERE c.contype = 'f' AND c.confrelid = 'public."user"'::regclass
''');
    final relations = {
      for (final row in rows)
        if (tables.contains((schema: row[0], name: row[1])))
          '"${row[0]}"."${row[1]}"': '"${row[2]}"',
    };
    expect(
      relations,
      isNotEmpty,
      reason: 'Missing viewer-owned snapshot storage',
    );
    return relations;
  }

  Future<Set<String>> stored(String viewer) async => {
    for (final entry in (await _relations).entries)
      for (final row in await db.execute('''
SELECT to_jsonb(s)::text FROM ${entry.key} s WHERE ${entry.value} = '$viewer'
'''))
        '${entry.key}:${row.single}',
  };

  Future<void> backdate(String viewer, Duration age) async {
    var changed = 0;
    for (final entry in (await _relations).entries) {
      // Move creation and expiry together to preserve the production TTL.
      final clocks = await db.execute('''
SELECT quote_ident(attname) FROM pg_attribute
WHERE attrelid = '${entry.key}'::regclass AND NOT attisdropped AND attgenerated = ''
  AND atttypid IN ('timestamptz'::regtype, 'timestamp'::regtype)
''');
      if (clocks.isEmpty) continue;
      final assignments = clocks.map(
        (row) =>
            "${row.single} = ${row.single} - interval '${age.inMicroseconds} microseconds'",
      );
      final rows = await db.execute('''
UPDATE ${entry.key} SET ${assignments.join(', ')} WHERE ${entry.value} = '$viewer' RETURNING 1
''');
      changed += rows.length;
    }
    expect(
      changed,
      greaterThan(0),
      reason: 'The expiry probe must age stored snapshots',
    );
  }
}
