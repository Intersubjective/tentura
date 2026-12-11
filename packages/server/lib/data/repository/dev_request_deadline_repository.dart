import 'package:drift_postgres/drift_postgres.dart' show PgDateTime;
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/domain/port/dev_request_deadline_port.dart';

import '../database/query_row_timestamp.dart';
import '../database/tentura_db.dart';

final class DevRequestDeadlineRepository implements DevRequestDeadlinePort {
  const DevRequestDeadlineRepository(this._database);

  final TenturaDb _database;

  @override
  Future<DevDeadlineRequest?> lockRequest(String id) async {
    final row = await _database
        .customSelect(
          r'SELECT user_id, status, end_at FROM public.beacon WHERE id = $1 AND kind = 0 FOR UPDATE',
          variables: [Variable<String>(id)],
        )
        .getSingleOrNull();
    if (row == null) return null;
    return (
      authorId: row.read<String>('user_id'),
      status: BeaconStatus.fromSmallint(row.read<int>('status')),
      endAt: readRowTimestamp(row, 'end_at'),
    );
  }

  @override
  Future<void> setEndAt(String id, DateTime endAt) async {
    await _database.managers.beacons
        .filter((row) => row.id.equals(id))
        .update(
          (row) => row(endAt: Value(PgDateTime(endAt))),
        );
  }

  @override
  Future<List<DevDeadlineNotice>> notifications(String id) async => [
    for (final row
        in await _database
            .customSelect(
              r'''
SELECT account_id, kind, source_event_key FROM public.notification_outbox
WHERE beacon_id = $1 ORDER BY created_at, id
''',
              variables: [Variable<String>(id)],
            )
            .get())
      (
        accountId: row.read<String>('account_id'),
        kind: row.read<String>('kind'),
        sourceEventKey: row.readNullable<String>('source_event_key'),
      ),
  ];
}
