part of '_migrations.dart';

/// A Request pin replacing its author's pin uses the Request write's revision
/// for the retained author tombstone. Ordinary deletes and FK cleanup keep
/// their existing revision and placement behavior.
final m0357 = Migration('0357', [
  _anchorFunctionFrom0335('bump_constellation_anchor_revision').replaceFirst(
    '  ELSIF NEW.tombstone_at IS NULL',
    '''
  ELSIF OLD.person_id IS NOT NULL AND NEW.person_id IS NULL
      AND NEW.tombstone_at IS NOT NULL AND NEW.revision > OLD.revision THEN
    -- The Request placement already advanced the cursor for this replacement.
    RETURN NEW;
  ELSIF NEW.tombstone_at IS NULL''',
  ),
  _anchorFunctionFrom0335('constellation_anchor_apply_ops')
      .replaceFirst('    IF p_delete[i] THEN', '''
    IF p_delete[i] AND p_target_kinds[i] = 'PERSON'
        AND i > 1 AND p_revisions[i] = p_revisions[i - 1] THEN
      -- A shared revision is assigned only to the author unpin that
      -- follows an accepted Request placement in this batch.
      UPDATE public.constellation_anchor
      SET person_id = NULL, tombstone_at = now(), revision = p_revisions[i]
      WHERE viewer_id = p_viewer_id
        AND target_kind = 'PERSON'
        AND target_id = p_target_ids[i]
        AND person_id IS NOT NULL;
      CONTINUE;
    ELSIF p_delete[i] THEN''')
      .replaceFirst(
        '''
    ELSIF p_target_kinds[i] = 'PERSON' THEN
      UPDATE public.constellation_anchor
      SET x_units = p_x[i],
          y_units = p_y[i],
          coordinate_space_version = p_coordinate_space_versions[i]
      WHERE viewer_id = p_viewer_id AND person_id = p_target_ids[i];
''',
        '''
    ELSIF p_target_kinds[i] = 'PERSON' THEN
      UPDATE public.constellation_anchor
      SET person_id = p_target_ids[i],
          tombstone_at = NULL,
          x_units = p_x[i],
          y_units = p_y[i],
          coordinate_space_version = p_coordinate_space_versions[i]
      WHERE viewer_id = p_viewer_id
        AND target_kind = 'PERSON'
        AND target_id = p_target_ids[i];
''',
      )
      .replaceFirst(
        '-- Anchor writes in input order: the revision trigger advances the locked\n'
            '  -- cursor by one per row, as the caller predicted.',
        '-- Apply writes and any shared revision in input order.',
      )
      .replaceFirst(
        '-- Every write advanced the cursor exactly once, so the final revision\n'
            '  -- proves each predicted one; a mismatch aborts rather than recording it.',
        '-- A mismatched final cursor aborts before recording operation results.',
      ),
]);

String _anchorFunctionFrom0335(String name) => m0335.statements.singleWhere(
  (sql) => sql.startsWith('CREATE OR REPLACE FUNCTION public.$name('),
);
