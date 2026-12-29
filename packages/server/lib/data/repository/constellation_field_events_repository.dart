import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/constellation/constellation_field_selection.dart';
import 'package:tentura_server/domain/entity/gql_public/image_public_record.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/constellation_field_events_port.dart';
import 'package:tentura_server/domain/port/dashboard_read_storage_port.dart';
import 'package:tentura_server/domain/request_context.dart';

import '../database/tentura_db.dart';
import 'constellation_field_repository.dart';
import 'field_population_sql.dart';

@LazySingleton(as: ConstellationFieldEventsPort)
final class ConstellationFieldEventsRepository
    implements ConstellationFieldEventsPort {
  ConstellationFieldEventsRepository(this._database, this._storage);

  final TenturaDb _database;
  final DashboardReadStoragePort _storage;

  @override
  Future<ConstellationFieldEvents<ImagePublicRecord>> fetchFieldEvents({
    required String viewerId,
  }) async {
    final rows = await _rows(viewerId);
    return (
      capped: rows.length > kConstellationRequestCap,
      events: [
        for (final row in rows.take(kConstellationRequestCap))
          _event(row).event,
      ],
    );
  }

  @override
  Future<List<ConstellationFieldEvent<ImagePublicRecord>>>
  fetchUnreadDashboardEvents() async {
    final viewer =
        RequestContext.current?.actor ?? (throw const UnauthorizedException());
    final bound = await _storage.transitionLowerBound();
    final rows = await _rows(viewer, dashboardBound: bound);
    final events = rows.map(_event).toList(growable: false);
    final marks = await _storage.readMarks(events.map((e) => e.identity));
    return [
      for (final entry in events)
        if (!marks.containsKey(entry.identity.key)) entry.event,
    ];
  }

  // Resolve access once per Request, not once per transition. The legacy
  // limit counts eligible transitions, including re-entries. The Dashboard
  // has no limit and its activation boundary applies only to transitions.
  Future<List<QueryRow>> _rows(String viewerId, {DateTime? dashboardBound}) {
    final cutoff = dashboardBound == null
        ? "now() - interval '${ConstellationFieldEventsPort.window.inHours} hours'"
        : r'$3::timestamptz';
    return _database
        .customSelect(
          '''
WITH ${dashboardBound == null ? '' : '$fieldPopulationCtesSql,'}
pinned AS (
  SELECT beacon_id FROM public.beacon_pinned WHERE user_id = \$1
), events AS (
  SELECT e.beacon_id, e.created_at, e.diff->>'toStatus' AS destination
  FROM public.beacon_activity_event e
  JOIN public.beacon b ON b.id = e.beacon_id
  WHERE e.type = ${BeaconActivityEventTypeBits.beaconLifecycleChanged}
    AND e.visibility = ${BeaconActivityEventVisibilityBits.public}
    AND e.created_at >= $cutoff
    AND e.diff->>'toStatus' IN ('${BeaconStatus.closed.smallintValue}', '${BeaconStatus.enoughHelp.smallintValue}')
    AND e.diff->>'fromStatus' IS DISTINCT FROM e.diff->>'toStatus'
    AND (b.is_discoverable OR b.id IN (SELECT beacon_id FROM pinned))
  ${dashboardBound == null ? '' : _publicationsSql}
), readable AS (
  SELECT public.beacon_readable_ids(\$1, ARRAY(
    SELECT b.id FROM public.beacon b
    WHERE b.id IN (SELECT beacon_id FROM events)
      AND b.kind = 0 AND b.user_id <> \$1 AND b.published_at IS NOT NULL
      AND public.field_item_visible(\$1, b.kind, b.id)
  )) AS id
)
SELECT t.beacon_id, t.created_at, t.destination, b.title, b.user_id,
       u.display_name, i.id::text AS avatar_id, i.hash AS avatar_hash,
       i.height AS avatar_height, i.width AS avatar_width,
       i.author_id AS avatar_author_id, i.created_at AS avatar_created_at
FROM events t
JOIN readable r ON r.id = t.beacon_id
JOIN public.beacon b ON b.id = t.beacon_id
JOIN public."user" u ON u.id = b.user_id
LEFT JOIN public.image i ON i.id = u.image_id
ORDER BY t.created_at DESC, t.beacon_id, t.destination
${dashboardBound == null ? 'LIMIT ${kConstellationRequestCap + 1}' : ''}
''',
          variables: [
            Variable.withString(viewerId),
            if (dashboardBound != null) ...[
              Variable.withString(kConstellationContext),
              Variable.withString(dashboardBound.toUtc().toIso8601String()),
            ],
          ],
        )
        .get();
  }

  // Overview gives visible and bond peers precedence over temporary peers,
  // and selects only the first explaining Request per temporary peer.
  static final _publicationsSql =
      '''
  UNION ALL
  SELECT b.id, b.published_at, NULL::text
  FROM public.beacon b
  WHERE b.status IN (${BeaconStatus.open.smallintValue}, ${BeaconStatus.needsMoreHelp.smallintValue}) AND b.kind = 0
    AND (
      b.id IN (SELECT beacon_id FROM pinned)
      OR (b.is_discoverable AND b.user_id IN (SELECT id FROM visible))
      OR b.id IN (
        SELECT DISTINCT ON (id) beacon_id FROM temporary
        WHERE id NOT IN (SELECT id FROM visible UNION SELECT id FROM bond)
        ORDER BY id, direction, beacon_id
      )
    )
    AND NOT ${constellationViewerParticipatesSql(viewerParam: r'$1', beaconAlias: 'b')}
''';

  static ({
    DashboardEventIdentity identity,
    ConstellationFieldEvent<ImagePublicRecord> event,
  })
  _event(QueryRow row) {
    final id = row.read<String>('beacon_id');
    final at =
        readCustomSelectTimestamptz(row.data['created_at']) ??
        (throw const FormatException('Missing event time'));
    final destination = row.readNullable<String>('destination');
    final type = destination == null
        ? ConstellationFieldEventType.newRequest
        : destination == '${BeaconStatus.closed.smallintValue}'
        ? ConstellationFieldEventType.closure
        : ConstellationFieldEventType.enoughHelp;
    final identity = type == ConstellationFieldEventType.newRequest
        ? DashboardEventIdentity.newRequest(id)
        : DashboardEventIdentity.transition(id, type, at);
    final event = ConstellationFieldEvent<ImagePublicRecord>(
      key: identity.key,
      type: type,
      beaconId: id,
      occurredAt: at,
      title: row.read<String>('title'),
      authorId: row.read<String>('user_id'),
      authorName: row.read<String>('display_name'),
      authorImage: readConstellationImage(row, 'avatar'),
    );
    return (identity: identity, event: event);
  }
}
