import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/dashboard_results_port.dart';

import '../database/tentura_db.dart';
import 'admitted_helpers_sql.dart';
import 'constellation_field_repository.dart';
import 'field_population_sql.dart';

@LazySingleton(as: DashboardResultsPort)
final class DashboardResultsRepository implements DashboardResultsPort {
  DashboardResultsRepository(this._database);

  final TenturaDb _database;

  // Reopening clears the confirmation. The event, not the confirmation or
  // updated_at, dates the result. Qualify on admission before filtering names.
  static final _eligible =
      '''
SELECT b.id, closed.closed_at
FROM public.beacon_closure_success s
JOIN public.beacon b ON b.id = s.beacon_id
CROSS JOIN LATERAL (
  SELECT e.created_at AS closed_at FROM public.beacon_activity_event e
  WHERE e.beacon_id = b.id AND $fieldPublicTransitionSql
    AND e.diff->>'toStatus' = '${BeaconStatus.closed.smallintValue}'
  ORDER BY e.created_at DESC LIMIT 1
) closed
WHERE b.kind = 0 AND b.status = ${BeaconStatus.closed.smallintValue}
  AND b.published_at IS NOT NULL AND public.field_item_visible(\$1, b.kind, b.id)
  AND EXISTS (SELECT 1 FROM public.beacon_admitted_helper h WHERE h.beacon_id = b.id)
''';

  @override
  Future<DashboardResultsPage> results({
    required String viewerId,
    required int limit,
    DashboardResultCursor? after,
  }) async {
    if (limit < 1 || limit > DashboardResultsPort.maxPageSize) {
      throw const IdWrongException(description: 'Invalid Dashboard page size');
    }
    // Page readable Requests before joining their rosters. As in the Field,
    // the batch content check also authorizes the embedded helper summaries.
    const seek = r'''
  AND (closed.closed_at < $3::timestamptz
       OR (closed.closed_at = $3::timestamptz AND b.id > $4))
''';
    final rows = await _database
        .customSelect(
          '''
WITH candidates AS (
  $_eligible ${after == null ? '' : seek}
), page AS (
  SELECT * FROM candidates
  WHERE id IN (SELECT public.beacon_readable_ids(\$1, ARRAY(SELECT id FROM candidates)))
  ORDER BY closed_at DESC, id LIMIT \$2
)
SELECT p.id, p.closed_at, b.title, b.user_id AS author_id, a.display_name AS author_name,
       i.id::text AS avatar_id, i.hash AS avatar_hash, i.height AS avatar_height,
       i.width AS avatar_width, i.author_id AS avatar_author_id, i.created_at AS avatar_created_at,
       helpers.*
FROM page p
JOIN public.beacon b ON b.id = p.id
JOIN public."user" a ON a.id = b.user_id
LEFT JOIN public.image i ON i.id = a.image_id
LEFT JOIN LATERAL (
  SELECT h.*, count(*) OVER ()::int AS total
  FROM ($visibleAdmittedHelpersSql) h WHERE h.beacon_id = p.id
  ORDER BY h.user_id LIMIT 3
) helpers ON true
ORDER BY p.closed_at DESC, p.id, helpers.user_id
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withInt(limit + 1),
            if (after != null) ...[
              Variable.withString(after.closedAt.toIso8601String()),
              Variable.withString(after.beaconId),
            ],
          ],
        )
        .get();
    final byId = <String, DashboardResult>{};
    for (final row in rows) {
      final id = row.read<String>('id');
      final result = byId.putIfAbsent(
        id,
        () => (
          beaconId: id,
          title: row.read<String>('title'),
          closedAt:
              readCustomSelectTimestamptz(row.data['closed_at']) ??
              (throw const FormatException('Missing closure time')),
          authorId: row.read<String>('author_id'),
          authorName: row.read<String>('author_name'),
          authorImage: readConstellationImage(row, 'avatar'),
          helpers: (total: row.readNullable<int>('total') ?? 0, people: []),
        ),
      );
      if (row.data['user_id'] != null) {
        result.helpers.people.add(readAdmittedHelper(row));
      }
    }
    return (
      results: byId.values.take(limit).toList(),
      hasMore: byId.length > limit,
    );
  }

  @override
  Future<DashboardHelpersPage> helpers({
    required String viewerId,
    required String beaconId,
    required String afterUserId,
  }) async {
    // Keep an authorized Request with no remaining people distinct from a
    // revoked or unknown Request, without disclosing which kind of denial.
    const limit = DashboardResultsPort.maxPageSize;
    final rows = await _database
        .customSelect(
          '''
WITH readable AS (
  $_eligible AND b.id = \$2 AND public.beacon_can_read_admitted_helpers(b.id, \$1)
)
SELECT h.* FROM readable b
LEFT JOIN ($visibleAdmittedHelpersSql) h ON h.beacon_id = b.id AND h.user_id > \$3
ORDER BY h.user_id LIMIT ${limit + 1}
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(beaconId),
            Variable.withString(afterUserId),
          ],
        )
        .get();
    if (rows.isEmpty) {
      throw const IdNotFoundException(
        description: 'Dashboard reference unavailable',
      );
    }
    return (
      people: [
        for (final row in rows.take(limit))
          if (row.data['user_id'] != null) readAdmittedHelper(row),
      ],
      hasMore: rows.length > limit,
    );
  }
}
