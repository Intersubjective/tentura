part of '_migrations.dart';

/// Cache plans for frequently called access checks without changing policy.
final m0410 = Migration('0410', [
  '''
ALTER FUNCTION public.beacon_can_read_content(text, text)
  SET plan_cache_mode = force_generic_plan
''',
  '''
ALTER FUNCTION public.beacon_access_reasons(text, text)
  SET plan_cache_mode = force_generic_plan
''',
  for (final edge in ['parent', 'root'])
    '''
CREATE OR REPLACE FUNCTION public.beacon_get_lineage_${edge}_beacon_id(
  beacon_row public.beacon, hasura_session json
) RETURNS text
LANGUAGE sql STABLE
AS \$\$
SELECT CASE
  WHEN beacon_row.stored_lineage_${edge}_beacon_id IS NULL THEN NULL
  WHEN public.beacon_can_read_content(
    beacon_row.stored_lineage_${edge}_beacon_id, hasura_session->>'x-hasura-user-id'
  ) THEN beacon_row.stored_lineage_${edge}_beacon_id
END;
\$\$
''',
  r'''
CREATE OR REPLACE FUNCTION public.person_bond(a_id text, b_id text) RETURNS boolean
LANGUAGE plpgsql STABLE
SET plan_cache_mode = force_generic_plan
AS $$
BEGIN
  RETURN nullif(btrim(coalesce(a_id, '')), '') IS NOT NULL
    AND nullif(btrim(coalesce(b_id, '')), '') IS NOT NULL
    AND a_id <> b_id
    AND NOT public.block_hides(a_id, b_id)
    AND EXISTS (
      SELECT 1
      FROM public.beacon_member ma
      JOIN public.beacon_member mb ON mb.beacon_id = ma.beacon_id
      JOIN public.beacon b ON b.id = ma.beacon_id
      WHERE ma.user_id = a_id
        AND mb.user_id = b_id
        AND b.status IN (0, 5, 7, 8)
        AND b.kind = 0
    );
END;
$$
''',
]);
