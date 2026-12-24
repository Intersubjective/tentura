import 'dart:convert';

import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:postgres/postgres.dart' show Type, TypedValue;
import 'package:tentura_server/domain/entity/constellation_layout_snapshot.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/constellation_layout_snapshot_repository_port.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/utils/id.dart';

import '../database/tentura_db.dart';
import 'constellation_viewer_tx.dart';
import 'owner_graph_unit_of_work.dart';

/// History snapshots kept per viewer; older ones go in the writing transaction.
const _historyLimit = 20;

// A shape is prepared before the client rechecks its session, projection
// and proposal. The existing per-viewer operation log publishes the snapshot
// atomically with the first batch. No separate commit or cleanup RPC can be
// lost on disconnect. Keep abandoned preparations out of the rolling history.
const _published = '''
(kind <> 1 OR reason <> 3 OR client_op_id IS NULL
 OR client_op_id NOT LIKE '$kConstellationShapeOpPrefix%'
 OR EXISTS (
   SELECT 1 FROM public.constellation_anchor_op_log op
   WHERE op.viewer_id = constellation_layout_snapshot.viewer_id
     AND op.client_op_id = constellation_layout_snapshot.client_op_id
 ))
''';

const _columns =
    'id, kind, reason, anchor_count, created_at::text AS created_at, '
    'anchors::text AS anchors, magnets::text AS magnets';

ConstellationLayoutSnapshot _fromRow(QueryRow row) =>
    ConstellationLayoutSnapshot(
      id: row.read<String>('id'),
      kind: ConstellationLayoutSnapshotKind.values[row.read<int>('kind')],
      reason: ConstellationLayoutSnapshotReason.values[row.read<int>('reason')],
      anchors: [
        for (final a
            in (jsonDecode(row.read<String>('anchors')) as List)
                .cast<Map<String, dynamic>>())
          ConstellationLayoutSnapshotAnchor(
            targetKind: ConstellationAnchorTargetKind.values.byName(
              a['targetKind'] as String,
            ),
            targetId: a['targetId'] as String,
            x: (a['x'] as num).toDouble(),
            y: (a['y'] as num).toDouble(),
            coordinateSpaceVersion: a['coordinateSpaceVersion'] as int,
          ),
      ],
      magnets: switch (row.readNullable<String>('magnets')) {
        null => null,
        final json => [
          for (final m
              in (jsonDecode(json) as List).cast<Map<String, dynamic>>())
            (
              tagId: m['tagId'] as String,
              xUnits: (m['xUnits'] as num).toDouble(),
              yUnits: (m['yUnits'] as num).toDouble(),
            ),
        ],
      },
      anchorCount: row.read<int>('anchor_count'),
      createdAt: DateTime.parse(row.read<String>('created_at')).toUtc(),
    );

/// Captures the viewer's anchors and magnets together inside the caller's
/// transaction and trims the history to the newest [_historyLimit]; a
/// favourite replaces the previous one.
Future<ConstellationLayoutSnapshot> insertConstellationLayoutSnapshot(
  TenturaDb db, {
  required String viewerId,
  required ConstellationLayoutSnapshotKind kind,
  required ConstellationLayoutSnapshotReason reason,
  required String clientOpId,
}) async {
  if (kind == ConstellationLayoutSnapshotKind.favourite) {
    await db
        .customSelect(
          r'''
UPDATE public.constellation_layout_snapshot SET kind = 1, created_at = clock_timestamp()
WHERE viewer_id = $1 AND kind = 0
RETURNING 1
''',
          variables: [Variable<String>(viewerId)],
        )
        .get();
  }
  final row = await db
      .customSelect(
        '''
INSERT INTO public.constellation_layout_snapshot
  (id, viewer_id, kind, reason, anchors, magnets, anchor_count, client_op_id)
SELECT \$1, \$2, \$3::smallint, \$4::smallint,
       coalesce(
         jsonb_agg(jsonb_build_object(
           'targetKind', lower(target_kind),
           'targetId', target_id,
           'x', x_units,
           'y', y_units,
           'coordinateSpaceVersion', coordinate_space_version
         )),
         '[]'::jsonb
       ),
       (SELECT coalesce(jsonb_agg(jsonb_build_object(
          'tagId', tag_id, 'xUnits', x_units, 'yUnits', y_units
        ) ORDER BY tag_id), '[]'::jsonb)
        FROM public.constellation_tag_magnet WHERE viewer_id = \$2),
       count(*)::integer,
       \$5
FROM public.constellation_anchor
WHERE viewer_id = \$2 AND tombstone_at IS NULL
RETURNING $_columns
''',
        variables: [
          Variable<String>(generateId('LS')),
          Variable<String>(viewerId),
          Variable<int>(kind.index),
          Variable<int>(reason.index),
          Variable<String>(clientOpId),
        ],
      )
      .getSingle();
  await db
      .customSelect(
        '''
DELETE FROM public.constellation_layout_snapshot
WHERE viewer_id = \$1 AND id IN (
  SELECT id FROM (
    SELECT id, row_number() OVER (
      PARTITION BY $_published ORDER BY created_at DESC, id DESC
    ) AS rank
    FROM public.constellation_layout_snapshot
    WHERE viewer_id = \$1 AND kind = 1
  ) ranked WHERE rank > \$2
)
RETURNING 1
''',
        variables: [
          Variable<String>(viewerId),
          const Variable<int>(_historyLimit),
        ],
      )
      .get();
  return _fromRow(row);
}

/// `constellation_layout_snapshot` (m0265). Writes are one transaction under
/// the viewer's owner scope, idempotent by `(viewerId, clientOpId)`.
@LazySingleton(as: ConstellationLayoutSnapshotRepositoryPort)
class ConstellationLayoutSnapshotRepository
    implements ConstellationLayoutSnapshotRepositoryPort {
  ConstellationLayoutSnapshotRepository(TenturaDb db)
    : this.withOwnerGraph(db, OwnerGraphUnitOfWork(db));

  @FactoryMethod()
  ConstellationLayoutSnapshotRepository.withOwnerGraph(
    this._db,
    this._ownerGraph,
  );

  final TenturaDb _db;
  final OwnerGraphTransactionPort _ownerGraph;

  @override
  Future<List<ConstellationLayoutSnapshot>> list(String viewerId) async {
    final rows = await _db
        .customSelect(
          '''
SELECT $_columns
FROM public.constellation_layout_snapshot
WHERE viewer_id = \$1 AND $_published
ORDER BY kind ASC, created_at DESC, id DESC
''',
          variables: [Variable<String>(viewerId)],
        )
        .get();
    // A prepared row may have become visible since the last trim.
    return rows.take(_historyLimit + (rows.firstOrNull?.read<int>('kind') == 0 ? 1 : 0)).map(_fromRow).toList();
  }

  @override
  Future<ConstellationLayoutSnapshot> save({
    required String viewerId,
    required ConstellationLayoutSnapshotKind kind,
    required ConstellationLayoutSnapshotReason reason,
    required String clientOpId,
  }) => _ownerGraph.run({viewerId}, viewerId, (_) async {
    // Read the operation after acquiring the owner lock so a retry can see
    // the previous holder's commit. The insert captures the layout in one read.
    final recorded = await _byOpId(viewerId, clientOpId);
    if (recorded != null) return recorded;
    return insertConstellationLayoutSnapshot(
      _db,
      viewerId: viewerId,
      kind: kind,
      reason: reason,
      clientOpId: clientOpId,
    );
  });

  @override
  Future<ConstellationLayoutSnapshot> restore({
    required String viewerId,
    required String snapshotId,
    required String clientOpId,
  }) => _ownerGraph.runRepeatableRead(viewerId, viewerId, (_) async {
    final row = await _db
        .customSelect(
          '''
SELECT $_columns
FROM public.constellation_layout_snapshot
WHERE id = \$1 AND viewer_id = \$2 AND $_published
''',
          variables: [
            Variable<String>(snapshotId),
            Variable<String>(viewerId),
          ],
        )
        .getSingleOrNull();
    if (row == null) {
      throw PeopleTagsException(
        peopleTagsCode: PeopleTagsExceptionCode.snapshotNotFound,
      );
    }
    final snapshot = _fromRow(row);
    final recorded = await _byOpId(viewerId, clientOpId);
    if (recorded != null &&
        recorded.reason == ConstellationLayoutSnapshotReason.restore) {
      return snapshot;
    }
    await _restoreLiveLayout(viewerId, clientOpId, snapshot);
    return snapshot;
  });

  @override
  Future<void> restoreFavourite({
    required String viewerId,
    required String snapshotId,
    required String clientOpId,
  }) => _ownerGraph.runRepeatableRead(viewerId, viewerId, (_) async {
    if (await _byOpId(viewerId, clientOpId) != null) return;
    final source = snapshotId.isEmpty
        ? null
        : await _db
              .customSelect(
                'SELECT $_columns FROM public.constellation_layout_snapshot '
                r'WHERE viewer_id = $1 AND id = $2 ' 'AND $_published',
                variables: [
                  Variable<String>(viewerId),
                  Variable<String>(snapshotId),
                ],
              )
              .getSingleOrNull();
    if (snapshotId.isNotEmpty && source == null) {
      throw PeopleTagsException(
        peopleTagsCode: PeopleTagsExceptionCode.snapshotNotFound,
      );
    }
    final alreadyFavourite =
        source?.read<int>('kind') ==
        ConstellationLayoutSnapshotKind.favourite.index;
    if (!alreadyFavourite) {
      await _db.customStatement(
        'UPDATE public.constellation_layout_snapshot SET kind = 1, created_at = clock_timestamp() '
        r'WHERE viewer_id = $1 AND kind = 0',
        [viewerId],
      );
    }
    // Record no-op restores too, so a replay preserves a newer favourite.
    await insertConstellationLayoutSnapshot(
      _db,
      viewerId: viewerId,
      kind: ConstellationLayoutSnapshotKind.history,
      reason: ConstellationLayoutSnapshotReason.restore,
      clientOpId: clientOpId,
    );
    if (source == null || alreadyFavourite) return;
    await _db.customStatement(
      'INSERT INTO public.constellation_layout_snapshot '
      '(id, viewer_id, kind, reason, anchors, magnets, anchor_count, client_op_id) '
      r'VALUES ($1, $2, 0, 1, $3::jsonb, $4::jsonb, $5, $6)',
      [
        generateId('LS'),
        viewerId,
        source.read<String>('anchors'),
        source.readNullable<String>('magnets'),
        source.read<int>('anchor_count'),
        generateId('LS'),
      ],
    );
  });

  Future<ConstellationLayoutSnapshot?> _byOpId(
    String viewerId,
    String clientOpId,
  ) async {
    final row = await _db
        .customSelect(
          '''
SELECT $_columns
FROM public.constellation_layout_snapshot
WHERE viewer_id = \$1 AND client_op_id = \$2
''',
          variables: [
            Variable<String>(viewerId),
            Variable<String>(clientOpId),
          ],
        )
        .getSingleOrNull();
    return row == null ? null : _fromRow(row);
  }

  Future<void> _restoreLiveLayout(
    String viewerId,
    String clientOpId,
    ConstellationLayoutSnapshot snapshot,
  ) async {
    final resolved = await _resolveAnchors(viewerId, snapshot.anchors);
    await lockConstellationViewerCursor(_db, viewerId);
    await insertConstellationLayoutSnapshot(
      _db,
      viewerId: viewerId,
      kind: ConstellationLayoutSnapshotKind.history,
      reason: ConstellationLayoutSnapshotReason.restore,
      clientOpId: clientOpId,
    );
    await _applyAnchors(viewerId, resolved);
    if (snapshot.magnets case final magnets?) {
      await _applyMagnets(viewerId, magnets);
    }
  }

  Future<void> _applyMagnets(
    String viewerId,
    List<ConstellationLayoutSnapshotMagnet> magnets,
  ) => _db.customStatement(
    r'''
WITH removed AS (
  DELETE FROM public.constellation_tag_magnet
  WHERE viewer_id = $1 AND NOT (tag_id = ANY($2::text[]))
)
INSERT INTO public.constellation_tag_magnet AS live
  (viewer_id, tag_id, x_units, y_units)
SELECT $1, s.tag_id, s.x, s.y
FROM unnest($2::text[], $3::double precision[], $4::double precision[]) AS s(tag_id, x, y)
JOIN public.person_tag t ON t.id = s.tag_id AND t.owner_id = $1
ON CONFLICT (viewer_id, tag_id) DO UPDATE
SET x_units = EXCLUDED.x_units, y_units = EXCLUDED.y_units,
    revision = live.revision + 1
WHERE (live.x_units, live.y_units) IS DISTINCT FROM (EXCLUDED.x_units, EXCLUDED.y_units)
''',
    [
      viewerId,
      TypedValue(Type.textArray, [for (final m in magnets) m.tagId]),
      TypedValue(Type.doubleArray, [for (final m in magnets) m.xUnits]),
      TypedValue(Type.doubleArray, [for (final m in magnets) m.yUnits]),
    ],
  );

  Future<List<ConstellationLayoutSnapshotAnchor>> _resolveAnchors(
    String viewerId,
    List<ConstellationLayoutSnapshotAnchor> anchors,
  ) async {
    const phantomKind = ConstellationAnchorTargetKind.phantom;
    final phantomIds = [
      for (final anchor in anchors)
        if (anchor.targetKind == phantomKind) anchor.targetId,
    ];
    final targetsByPhantomId = <String, ConstellationAnchorTarget>{};
    if (phantomIds.isNotEmpty) {
      final rows = await _db
          .customSelect(
            r'''
SELECT id, merged_at IS NULL AS active, merged_user_id
FROM public.phantom
WHERE owner_id = $1 AND id = ANY($2::text[])
''',
            variables: [
              Variable<String>(viewerId),
              Variable(TypedValue(Type.textArray, phantomIds)),
            ],
          )
          .get();
      for (final row in rows) {
        final id = row.read<String>('id');
        if (row.read<bool>('active')) {
          targetsByPhantomId[id] = ConstellationAnchorPhantomTarget(id);
        } else if (row.readNullable<String>('merged_user_id')
            case final userId?) {
          targetsByPhantomId[id] = ConstellationAnchorPersonTarget(userId);
        }
      }
    }

    final resolved =
        <
          (ConstellationAnchorTargetKind, String),
          ConstellationLayoutSnapshotAnchor
        >{};
    for (final anchor in anchors) {
      if (anchor.targetKind != phantomKind) {
        resolved.putIfAbsent((
          anchor.targetKind,
          anchor.targetId,
        ), () => anchor);
        continue;
      }
      final target = targetsByPhantomId[anchor.targetId];
      if (target == null) continue;
      // The saved phantom position takes precedence regardless of input order.
      resolved[(target.kind, target.id)] = ConstellationLayoutSnapshotAnchor(
        targetKind: target.kind,
        targetId: target.id,
        x: anchor.x,
        y: anchor.y,
        coordinateSpaceVersion: anchor.coordinateSpaceVersion,
      );
    }
    return resolved.values.toList();
  }

  /// Makes the live anchors equal [anchors] for targets that still exist and
  /// unpins the rest. A target that is gone keeps its stored (tombstone)
  /// position, so it is still there when the target returns.
  Future<void> _applyAnchors(
    String viewerId,
    List<ConstellationLayoutSnapshotAnchor> anchors,
  ) async {
    final kinds = [for (final a in anchors) a.targetKind.name];
    final ids = [for (final a in anchors) a.targetId];
    final xs = [for (final a in anchors) a.x];
    final ys = [for (final a in anchors) a.y];
    final spaces = [for (final a in anchors) a.coordinateSpaceVersion];
    final newIds = [for (final _ in anchors) generateId('CA')];
    Variable<Object> textArray(List<String> v) =>
        Variable(TypedValue(Type.textArray, v));

    final unpinned = await _db
        .customSelect(
          r'''
DELETE FROM public.constellation_anchor
WHERE viewer_id = $1 AND tombstone_at IS NULL
  AND (target_kind, target_id) NOT IN (
    SELECT upper(s.kind), s.id FROM unnest($2::text[], $3::text[]) AS s(kind, id)
  )
RETURNING target_kind, target_id
''',
          variables: [
            Variable<String>(viewerId),
            textArray(kinds),
            textArray(ids),
          ],
        )
        .get();
    final moved = await _db
        .customSelect(
          r'''
UPDATE public.constellation_anchor a
SET x_units = s.x, y_units = s.y, coordinate_space_version = s.cs,
    person_id = CASE WHEN s.kind = 'person' THEN s.id END,
    beacon_id = CASE WHEN s.kind = 'beacon' THEN s.id END,
    phantom_id = CASE WHEN s.kind = 'phantom' THEN s.id END,
    is_unpinned = false, tombstone_at = NULL
FROM unnest($2::text[], $3::text[], $4::double precision[],
            $5::double precision[], $6::integer[]) AS s(kind, id, x, y, cs)
WHERE a.viewer_id = $1 AND a.target_kind = upper(s.kind) AND a.target_id = s.id
  AND ((a.tombstone_at IS NULL AND (a.x_units, a.y_units, a.coordinate_space_version)
        IS DISTINCT FROM (s.x, s.y, s.cs))
    OR (a.is_unpinned AND (
      (s.kind = 'person' AND EXISTS (SELECT 1 FROM public."user" u WHERE u.id = s.id))
      OR (s.kind = 'beacon' AND EXISTS (SELECT 1 FROM public.beacon b WHERE b.id = s.id))
      OR s.kind = 'phantom')))
RETURNING a.target_kind, a.target_id
''',
          variables: [
            Variable<String>(viewerId),
            textArray(kinds),
            textArray(ids),
            Variable(TypedValue(Type.doubleArray, xs)),
            Variable(TypedValue(Type.doubleArray, ys)),
            Variable(TypedValue(Type.integerArray, spaces)),
          ],
        )
        .get();
    final placed = await _db
        .customSelect(
          r'''
INSERT INTO public.constellation_anchor (
  id, viewer_id, person_id, beacon_id, phantom_id,
  x_units, y_units, coordinate_space_version, revision, placed_at
)
SELECT s.new_id, $1,
       CASE WHEN s.kind = 'person' THEN s.id END,
       CASE WHEN s.kind = 'beacon' THEN s.id END,
       CASE WHEN s.kind = 'phantom' THEN s.id END,
       s.x, s.y, s.cs, 0, 'epoch'::timestamptz
FROM unnest($2::text[], $3::text[], $4::double precision[],
            $5::double precision[], $6::integer[], $7::text[])
     AS s(kind, id, x, y, cs, new_id)
WHERE (
    (s.kind = 'person' AND EXISTS (
      SELECT 1 FROM public."user" u WHERE u.id = s.id))
    OR (s.kind = 'beacon' AND EXISTS (
      SELECT 1 FROM public.beacon b WHERE b.id = s.id))
    OR s.kind = 'phantom'
  )
  AND NOT EXISTS (
    SELECT 1 FROM public.constellation_anchor a
    WHERE a.viewer_id = $1 AND a.target_kind = upper(s.kind)
      AND a.target_id = s.id)
RETURNING target_kind, target_id
''',
          variables: [
            Variable<String>(viewerId),
            textArray(kinds),
            textArray(ids),
            Variable(TypedValue(Type.doubleArray, xs)),
            Variable(TypedValue(Type.doubleArray, ys)),
            Variable(TypedValue(Type.integerArray, spaces)),
            textArray(newIds),
          ],
        )
        .get();
    final touched = [...unpinned, ...moved, ...placed];
    if (touched.isEmpty) return;
    // A conditional write (ifRevision) based on an earlier revision of any
    // touched target conflicts from now on.
    await _db
        .customSelect(
          r'''
INSERT INTO public.constellation_anchor_target_watermark
  (viewer_id, target_kind, target_id, revision)
SELECT $1, t.kind, t.id, (
  SELECT revision FROM public.constellation_anchor_cursor WHERE viewer_id = $1
)
FROM unnest($2::text[], $3::text[]) AS t(kind, id)
ON CONFLICT (viewer_id, target_kind, target_id)
DO UPDATE SET revision = EXCLUDED.revision
RETURNING 1
''',
          variables: [
            Variable<String>(viewerId),
            textArray([for (final r in touched) r.read<String>('target_kind')]),
            textArray([for (final r in touched) r.read<String>('target_id')]),
          ],
        )
        .get();
  }
}
