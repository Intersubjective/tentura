part of '_migrations.dart';

/// An explicit release is retained for conditional writes, but unlike an FK
/// tombstone it must not reserve a place in the Field. Existing DELETEs still
/// remove the row. Keep the batch cursor, watermark and op-log logic together.
final m0395 = Migration('0395', [
  '''
ALTER TABLE public.constellation_anchor
  ADD COLUMN is_unpinned boolean NOT NULL DEFAULT false,
  ADD CONSTRAINT constellation_anchor_unpinned_chk
    CHECK (NOT is_unpinned OR tombstone_at IS NOT NULL)
''',
  '''
DROP FUNCTION public.constellation_anchor_apply_ops(
  text, boolean[], boolean[], text[], text[], text[], double precision[],
  double precision[], integer[], text[], text[], jsonb[], bigint[])
''',
  m0357.statements.last
      .replaceFirst(
        'p_revisions bigint[]',
        "p_revisions bigint[], p_unpin boolean[] DEFAULT '{}'",
      )
      .replaceFirst('    ELSIF p_delete[i] THEN', '''
    ELSIF p_unpin[i] THEN
      UPDATE public.constellation_anchor
      SET person_id = NULL, beacon_id = NULL, phantom_id = NULL,
          is_unpinned = true, tombstone_at = now()
      WHERE viewer_id = p_viewer_id AND target_kind = p_target_kinds[i]
        AND target_id = p_target_ids[i] AND tombstone_at IS NULL;
    ELSIF p_delete[i] THEN''')
      .replaceFirst(
        RegExp(
          r"    ELSIF p_target_kinds\[i\] = 'PERSON' THEN.*?    END IF;",
          dotAll: true,
        ),
        '''
    ELSE
      UPDATE public.constellation_anchor
      SET person_id = CASE WHEN p_target_kinds[i] = 'PERSON' THEN p_target_ids[i] END,
          beacon_id = CASE WHEN p_target_kinds[i] = 'BEACON' THEN p_target_ids[i] END,
          phantom_id = CASE WHEN p_target_kinds[i] = 'PHANTOM' THEN p_target_ids[i] END,
          tombstone_at = NULL, is_unpinned = false,
          x_units = p_x[i], y_units = p_y[i],
          coordinate_space_version = p_coordinate_space_versions[i]
      WHERE viewer_id = p_viewer_id AND target_kind = p_target_kinds[i]
        AND target_id = p_target_ids[i];
    END IF;''',
      ),
]);
