import 'package:postgres/postgres.dart' show Type, TypedValue;
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_server/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/utils/id.dart';

import '../database/tentura_db.dart' hide ConstellationAnchor;
import 'owner_graph_unit_of_work.dart';

Future<
  ({
    ConstellationAnchorWatermark watermark,
    ConstellationAnchorRevision resetRevision,
  })
>
lockConstellationViewerCursor(TenturaDb db, String viewerId) async {
  Future<QueryRow?> lock() => db
      .customSelect(
        r'''
SELECT revision, reset_revision
FROM public.constellation_anchor_cursor
WHERE viewer_id = $1
FOR UPDATE
''',
        variables: [Variable<String>(viewerId)],
      )
      .getSingleOrNull();
  // The cursor row exists after the viewer's first write; create it once.
  var row = await lock();
  if (row == null) {
    await _ensureViewerCursor(db, viewerId);
    row = await lock();
  }
  return (
    watermark: ConstellationAnchorWatermark(
      ConstellationAnchorRevision(row!.read<BigInt>('revision')),
    ),
    resetRevision: ConstellationAnchorRevision(
      row.read<BigInt>('reset_revision'),
    ),
  );
}

Future<void> _ensureViewerCursor(TenturaDb db, String viewerId) async {
  await db.customStatement(
    r'''
INSERT INTO public.constellation_anchor_cursor (viewer_id)
VALUES ($1)
ON CONFLICT (viewer_id) DO NOTHING
''',
    [viewerId],
  );
}

/// Places an anchor as part of an existing owner-graph mutation.
/// Advances the named watermarks with the placement. A repeated placement
/// reuses its revision when the position and watermarks still match, unless
/// [forceRevision] is requested.
Future<void> placeAnchorInOwnerScope(
  TenturaDb db, {
  required OwnerGraphScope scope,
  required String viewerId,
  required ConstellationAnchorTarget target,
  required ConstellationAnchorPosition position,
  required Set<ConstellationAnchorTarget> additionalWatermarkTargets,
  bool forceRevision = false,
}) async {
  requireOwnerGraphScope(db, scope, viewerId);
  final targets = {target, ...additionalWatermarkTargets};
  await lockConstellationViewerCursor(db, viewerId);
  // An INSERT attempted against an existing anchor would still fire the
  // BEFORE INSERT revision trigger. Insert only when the row is absent.
  await db.customStatement(
    r'''
WITH named_targets AS (
  SELECT * FROM unnest($8::text[], $9::text[]) AS t(kind, id)
), moved AS (
  UPDATE public.constellation_anchor AS a
  SET person_id = CASE WHEN $3 = 'PERSON' THEN $4 END,
      beacon_id = CASE WHEN $3 = 'BEACON' THEN $4 END,
      phantom_id = CASE WHEN $3 = 'PHANTOM' THEN $4 END,
      target_kind = $3, target_id = $4, tombstone_at = NULL, is_unpinned = false,
      x_units = $5, y_units = $6, coordinate_space_version = $7
  WHERE a.viewer_id = $1 AND a.target_kind = $3 AND a.target_id = $4
    AND ($10::boolean OR a.tombstone_at IS NOT NULL
      OR (a.x_units, a.y_units, a.coordinate_space_version)
         IS DISTINCT FROM ($5, $6, $7)
      OR EXISTS (
        SELECT 1 FROM named_targets t
        LEFT JOIN public.constellation_anchor_target_watermark w
          ON w.viewer_id = $1 AND w.target_kind = t.kind AND w.target_id = t.id
        WHERE w.revision IS DISTINCT FROM a.revision
      ))
  RETURNING revision
), placed AS (
  INSERT INTO public.constellation_anchor (
    id, viewer_id, person_id, beacon_id, phantom_id, target_kind, target_id,
    x_units, y_units, coordinate_space_version, revision, placed_at
  )
  SELECT $2, $1,
         CASE WHEN $3 = 'PERSON' THEN $4 END,
         CASE WHEN $3 = 'BEACON' THEN $4 END,
         CASE WHEN $3 = 'PHANTOM' THEN $4 END,
         $3, $4, $5, $6, $7, 0, 'epoch'::timestamptz
  WHERE NOT EXISTS (
    SELECT 1 FROM public.constellation_anchor
    WHERE viewer_id = $1 AND target_kind = $3 AND target_id = $4
  )
  RETURNING revision
)
INSERT INTO public.constellation_anchor_target_watermark
  (viewer_id, target_kind, target_id, revision)
SELECT $1, t.kind, t.id, saved.revision
FROM named_targets t
CROSS JOIN (SELECT revision FROM moved UNION ALL SELECT revision FROM placed) saved
ON CONFLICT (viewer_id, target_kind, target_id)
DO UPDATE SET revision = EXCLUDED.revision
''',
    [
      viewerId,
      generateId('CA'),
      target.kind.wireValue,
      target.id,
      position.xUnits,
      position.yUnits,
      position.coordinateSpaceVersion,
      TypedValue(Type.textArray, [for (final t in targets) t.kind.wireValue]),
      TypedValue(Type.textArray, [for (final t in targets) t.id]),
      forceRevision,
    ],
  );
}
