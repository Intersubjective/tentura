import 'dart:convert';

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

  String get _viewer =>
      RequestContext.current?.actor ?? (throw const UnauthorizedException());

  @override
  Future<List<ConstellationFieldEvent<ImagePublicRecord>>>
  fetchUnreadDashboardEvents() async {
    final viewer = _viewer;
    final bound = await _storage.transitionLowerBound(viewer);
    final rows = await _rows(viewer, dashboardBound: bound);
    final events = rows.map(_event).toList(growable: false);
    final marks = await _storage.readMarks(events.map((e) => e.identity));
    return [
      for (final entry in events)
        if (!marks.containsKey(entry.identity.key)) entry.event,
    ];
  }

  // Keep the Field, V2 and snapshot access wall identical, including the
  // publication exception to the transition window.
  static final _transitions =
      '''
  SELECT e.beacon_id, e.created_at, e.diff->>'toStatus' AS destination
  FROM public.beacon_activity_event e
  JOIN public.beacon b ON b.id = e.beacon_id
  WHERE e.type = ${BeaconActivityEventTypeBits.beaconLifecycleChanged}
    AND e.visibility = ${BeaconActivityEventVisibilityBits.public}
    AND e.diff->>'toStatus' IN ('${BeaconStatus.closed.smallintValue}', '${BeaconStatus.enoughHelp.smallintValue}')
    AND e.diff->>'fromStatus' IS DISTINCT FROM e.diff->>'toStatus'
    AND (b.is_discoverable OR b.id IN (SELECT beacon_id FROM pinned))
''';

  static const _readable = '''
readable AS (
  SELECT public.beacon_readable_ids(\$1, ARRAY(
    SELECT b.id FROM public.beacon b
    WHERE b.id IN (SELECT beacon_id FROM events)
      AND b.kind = 0 AND b.user_id <> \$1 AND b.published_at IS NOT NULL
      AND public.field_item_visible(\$1, b.kind, b.id)
  )) AS id
)
''';

  static final _fieldSource =
      '''
WITH $fieldPinnedCteSql, events AS (
  $_transitions AND e.created_at >= now() - interval '${ConstellationFieldEventsPort.window.inHours} hours'
), $_readable
''';

  static final _dashboardSource =
      '''
WITH $fieldPopulationCtesSql, $fieldPinnedCteSql, events AS (
  $_transitions AND e.created_at >= \$3::timestamptz
  $_publicationsSql
), $_readable
''';

  static const _columns = '''
t.beacon_id, t.created_at, t.destination, b.title, b.user_id,
       u.display_name, i.id::text AS avatar_id, i.hash AS avatar_hash,
       i.height AS avatar_height, i.width AS avatar_width,
       i.author_id AS avatar_author_id, i.created_at AS avatar_created_at
''';

  static const _details = '''
JOIN public.beacon b ON b.id = t.beacon_id
JOIN public."user" u ON u.id = b.user_id
LEFT JOIN public.image i ON i.id = u.image_id
''';

  Future<List<QueryRow>> _rows(String viewerId, {DateTime? dashboardBound}) {
    return _database
        .customSelect(
          '''
${dashboardBound == null ? _fieldSource : _dashboardSource}
SELECT $_columns
FROM events t
JOIN readable r ON r.id = t.beacon_id
$_details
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

  static final _publicationsSql =
      '''
  UNION ALL
  SELECT b.id, b.published_at, NULL::text
  FROM public.beacon b
  WHERE b.status IN (${BeaconStatus.open.smallintValue}, ${BeaconStatus.needsMoreHelp.smallintValue}) AND b.kind = 0
    AND ($fieldRequestSourceSql)
    AND NOT $fieldViewerParticipatesSql
''';

  static ({
    DashboardEventIdentity identity,
    ConstellationFieldEventType type,
    DateTime at,
  })
  _identity(QueryRow row) {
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
    return (identity: identity, type: type, at: at);
  }

  static ({
    DashboardEventIdentity identity,
    ConstellationFieldEvent<ImagePublicRecord> event,
  })
  _event(QueryRow row) {
    final (:identity, :type, :at) = _identity(row);
    final event = ConstellationFieldEvent<ImagePublicRecord>(
      key: identity.key,
      type: type,
      beaconId: identity.beaconId,
      occurredAt: at,
      title: row.read<String>('title'),
      authorId: row.read<String>('user_id'),
      authorName: row.read<String>('display_name'),
      authorImage: readConstellationImage(row, 'avatar'),
    );
    return (identity: identity, event: event);
  }

  static const _invalidReference = IdNotFoundException(
    description: 'Dashboard reference unavailable',
  );

  @override
  Future<List<DashboardEventIdentity>> resolveSelection(
    String reference,
  ) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT t.beacon_id, t.created_at, t.destination
FROM public.dashboard_event_snapshot s
LEFT JOIN public.dashboard_event_snapshot_item t USING (selection)
WHERE s.viewer_id = $1 AND s.selection = $2 AND s.expires_at > statement_timestamp()
ORDER BY t.position
''',
          variables: [
            Variable.withString(_viewer),
            Variable.withString(reference),
          ],
        )
        .get();
    if (rows.isEmpty) throw _invalidReference;
    return [
      for (final row in rows)
        if (row.data['beacon_id'] != null) _identity(row).identity,
    ];
  }

  @override
  Future<void> cleanupExpiredSnapshots() => _database.customStatement(
    'DELETE FROM public.dashboard_event_snapshot WHERE expires_at <= statement_timestamp()',
  );

  @override
  Future<DashboardEventSnapshot> readDashboardSnapshot({
    required List<String> displayedRequestIds,
    required String? continuation,
    String? viewerId,
  }) async {
    final viewer = viewerId ?? _viewer;
    final bound = await _storage.transitionLowerBound(viewer);
    if (continuation == null) await cleanupExpiredSnapshots();
    final actor = Variable.withString(viewer);
    final context = Variable.withString(kConstellationContext);
    final cutoff = Variable.withString(bound.toUtc().toIso8601String());
    final displayed = Variable.withString(jsonEncode(displayedRequestIds));
    final query = continuation == null
        ? _database.customSelect(
            '$_dashboardSource, $_capture, $_page',
            variables: [
              actor,
              context,
              cutoff,
              displayed,
              Variable.withInt(dashboardSnapshotPolicy.lifetime.inSeconds),
              Variable.withInt(dashboardSnapshotPolicy.maxSnapshotsPerViewer),
            ],
          )
        : _database.customSelect(
            '$_dashboardSource, $_resume, $_page',
            variables: [
              actor,
              context,
              cutoff,
              displayed,
              Variable.withString(continuation),
            ],
          );
    final rows = await query.get();
    if (rows.isEmpty) throw _invalidReference;
    final first = rows.first;
    final last = rows.last;
    final badges = first.readNullable<String>('badges');
    return (
      events: [
        for (final row in rows)
          if (row.data['beacon_id'] != null) _event(row).event,
      ],
      totalUnread: first.read<int>('total'),
      openNew: first.read<int>('open_new'),
      unreadRequestIds: badges == null
          ? <String>{}
          : (jsonDecode(badges) as List).cast<String>().toSet(),
      selection: first.read<String>('selection'),
      continuation: last.data['position'] == last.data['last_position']
          ? null
          : last.readNullable<String>('cursor_id'),
    );
  }

  static const _page =
      '''
summary AS (
  SELECT count(*) AS total, count(*) FILTER (WHERE destination IS NULL) AS open_new,
         max(position) AS last_position,
         json_agg(beacon_id) FILTER (WHERE destination IS NULL AND beacon_id IN (
           SELECT json_array_elements_text(\$4::text::json)
         ))::text AS badges
  FROM members
), page AS (
  SELECT m.* FROM members m, snapshot s
  WHERE m.position > s.after_position
  ORDER BY m.position LIMIT $kConstellationRequestCap
), details AS (
  SELECT t.position, t.cursor_id, $_columns
  FROM page t
  $_details
)
SELECT s.selection, summary.total, summary.open_new, summary.last_position,
       CASE WHEN row_number() OVER (ORDER BY d.position) = 1 THEN summary.badges END AS badges,
       d.*
FROM snapshot s CROSS JOIN summary LEFT JOIN details d ON true
ORDER BY d.position
''';

  // Match durable marks at the same microsecond precision as
  // DashboardEventIdentity. A publication keeps its identity across reopens.
  static final _eventKey =
      '''
e.beacon_id || ':' ||
    CASE WHEN e.destination IS NULL THEN 'newRequest'
         ELSE (CASE e.destination WHEN '${BeaconStatus.closed.smallintValue}' THEN 'closure' ELSE 'enoughHelp' END)
           || ':' || (extract(epoch FROM e.created_at) * 1000000)::bigint::text END
''';

  static final _unread =
      '''
NOT EXISTS (
  SELECT 1 FROM public.dashboard_event_read m
  WHERE m.viewer_id = \$1 AND m.event_key = $_eventKey
)
''';

  // Rank before filtering marks. Three interleaved sequences give each
  // identity a unique immutable position, even when a type runs out.
  static final _capture =
      '''
snapshot AS (
  SELECT public.reserve_dashboard_snapshot(\$1, \$5::int, \$6::int) AS selection, 0 AS after_position
), ranked AS (
  SELECT t.*, 3 * row_number() OVER (
    PARTITION BY destination ORDER BY created_at DESC, beacon_id
  ) + CASE WHEN destination IS NULL THEN 0
           WHEN destination = '${BeaconStatus.closed.smallintValue}' THEN 1 ELSE 2 END AS position
  FROM (SELECT DISTINCT e.* FROM events e JOIN readable r ON r.id = e.beacon_id) t
), members AS (
  INSERT INTO public.dashboard_event_snapshot_item
    (selection, position, beacon_id, created_at, destination)
  SELECT s.selection, e.position, e.beacon_id, e.created_at, e.destination
  FROM ranked e CROSS JOIN snapshot s WHERE $_unread
  RETURNING *
)
''';

  static const _sameEvent = '''
t.beacon_id = e.beacon_id AND t.destination IS NOT DISTINCT FROM e.destination
AND (t.destination IS NULL OR t.created_at = e.created_at)
''';

  // Resolve the anchor independently of live eligibility: it may itself
  // have been read or revoked. Never rerank or add later arrivals.
  static final _resume =
      '''
snapshot AS (
  SELECT s.selection, t.position AS after_position
  FROM public.dashboard_event_snapshot s
  JOIN public.dashboard_event_snapshot_item t USING (selection)
  WHERE t.cursor_id = \$5 AND s.viewer_id = \$1 AND s.expires_at > statement_timestamp()
), members AS (
  SELECT e.* FROM snapshot s JOIN public.dashboard_event_snapshot_item e USING (selection)
  JOIN readable r ON r.id = e.beacon_id
  WHERE $_unread AND EXISTS (
    SELECT 1 FROM events t WHERE $_sameEvent
  )
)
''';

  @override
  Future<DashboardReadResult> applyDashboardRead(
    DashboardReadCommand command,
    String operationId, {
    String? viewerId,
  }) async {
    final viewer = viewerId ?? _viewer;
    if (operationId.trim().isEmpty ||
        operationId.length > kDashboardReadStringLimit) {
      throw const IdWrongException();
    }
    final actor = Variable.withString(viewer);
    final operation = Variable.withString(operationId);
    return _database.withMutatingUser(viewer, () async {
      final bound = await _storage.transitionLowerBound(viewer);
      // Same lock as reserve_dashboard_snapshot. Check the operation in a
      // fresh statement after any concurrent writer commits, before checking
      // expiry: even an expired selection can have a lost response.
      await _database.customStatement(
        r'SELECT 1 FROM public.dashboard_activation WHERE viewer_id = $1 FOR UPDATE',
        [viewer],
      );
      final previous = await _database
          .customSelect(
            r'''
SELECT receipt, revision FROM public.dashboard_read_operation
WHERE viewer_id = $1 AND operation_id = $2
''',
            variables: [actor, operation],
          )
          .getSingleOrNull();
      if (previous != null) return _result(previous);

      final context = Variable.withString(kConstellationContext);
      final cutoff = Variable.withString(bound.toUtc().toIso8601String());
      final query = switch (command) {
        ReadDashboardEvent(:final eventKey) => _database.customSelect(
          '$_dashboardSource, $_markExact',
          variables: [
            actor,
            context,
            cutoff,
            operation,
            Variable.withString(eventKey),
          ],
        ),
        ReadDashboardSelection(:final selection, :final beaconId) =>
          _database.customSelect(
            '$_dashboardSource, $_markSelection',
            variables: [
              actor,
              context,
              cutoff,
              operation,
              Variable.withString(selection),
              Variable<String>(beaconId),
            ],
          ),
        UndoDashboardRead(:final receipt, :final requireUnexpiredReceipt) =>
          _database.customSelect(
            '$_dashboardSource, $_undo',
            variables: [
              actor,
              context,
              cutoff,
              Variable.withString(receipt),
              Variable.withBool(requireUnexpiredReceipt),
            ],
          ),
      };
      final outcome = await query.getSingleOrNull();
      if (outcome == null) throw _invalidReference;
      if (outcome.read<bool>('changed')) {
        // PostgreSQL delivers the single NOTIFY only on successful commit.
        await _database.customStatement(
          r'''
UPDATE public.dashboard_activation SET revision = revision + 1
WHERE viewer_id = $1 RETURNING public.emit_realtime_entity_change(
  'constellation_field', 'global', 'update', ARRAY[viewer_id])
''',
          [viewer],
        );
      }
      final sourceSelection = switch (command) {
        ReadDashboardSelection(:final selection) => selection,
        _ => null,
      };
      final saved = await _database
          .customSelect(
            r'''
INSERT INTO public.dashboard_read_operation
  (viewer_id, operation_id, revision, source_selection, undo_expires_at)
SELECT viewer_id, $2, revision, $3,
       COALESCE($4::text::timestamptz, statement_timestamp() + make_interval(secs => $5))
FROM public.dashboard_activation WHERE viewer_id = $1
RETURNING receipt, revision
''',
            variables: [
              actor,
              operation,
              Variable<String>(sourceSelection),
              Variable<String>(outcome.readNullable<String>('undo_expires_at')),
              Variable.withInt(dashboardSnapshotPolicy.lifetime.inSeconds),
            ],
          )
          .getSingle();
      return _result(saved);
    });
  }

  static DashboardReadResult _result(QueryRow row) => (
    receipt: row.read<String>('receipt'),
    revision: row.read<int>('revision'),
  );

  // A later explicit read protects the old mark without taking ownership of
  // it. Only an insert returns true, so protection alone is not a read delta.
  static const _mark = r'''
written AS (
  INSERT INTO public.dashboard_event_read AS m
    (viewer_id, beacon_id, event_key, operation_id, undoable)
  SELECT $1, beacon_id, event_key, $4, true FROM targets
  ON CONFLICT (viewer_id, event_key) DO UPDATE SET undoable = false
  WHERE m.undoable
  RETURNING undoable
)
SELECT EXISTS (SELECT 1 FROM written WHERE undoable) AS changed
''';

  static final _markExact =
      '''
targets AS (
  SELECT DISTINCT e.beacon_id, $_eventKey AS event_key
  FROM events e JOIN readable r ON r.id = e.beacon_id
  WHERE $_eventKey = \$5
), $_mark
''';

  // An empty valid snapshot returns a no-op; an unavailable one returns no
  // row. Intersect in PostgreSQL so unloaded members never cross the wire.
  static final _markSelection =
      '''
snapshot AS (
  SELECT selection, expires_at FROM public.dashboard_event_snapshot
  WHERE viewer_id = \$1 AND selection = \$5 AND expires_at > statement_timestamp()
), targets AS (
  SELECT DISTINCT e.beacon_id, $_eventKey AS event_key
  FROM snapshot s JOIN public.dashboard_event_snapshot_item t USING (selection)
  JOIN events e ON $_sameEvent
  JOIN readable r ON r.id = e.beacon_id
  WHERE (\$6::text IS NULL OR e.beacon_id = \$6)
), $_mark, expires_at::text AS undo_expires_at FROM snapshot
''';

  // Consume the receipt even for a partial undo: a later retry cannot revive
  // a skipped mark when access returns. All CTEs see the pre-update row.
  static final _undo =
      '''
original AS (
  SELECT o.operation_id
  FROM public.dashboard_read_operation o
  LEFT JOIN public.dashboard_event_snapshot s
    ON s.selection = o.source_selection AND s.viewer_id = o.viewer_id
  WHERE o.viewer_id = \$1 AND o.receipt = \$4
    AND (NOT \$5 OR LEAST(o.undo_expires_at, s.expires_at) > statement_timestamp())
), consumed AS (
  UPDATE public.dashboard_read_operation o SET undone = true
  FROM original r
  WHERE o.viewer_id = \$1 AND o.operation_id = r.operation_id AND NOT o.undone
  RETURNING o.operation_id
), restored AS (
  DELETE FROM public.dashboard_event_read m
  USING consumed c, events e JOIN readable r ON r.id = e.beacon_id
  WHERE m.viewer_id = \$1 AND m.operation_id = c.operation_id AND m.undoable
    AND m.event_key = $_eventKey
  RETURNING 1
)
SELECT EXISTS (SELECT 1 FROM restored) AS changed FROM original
''';
}
