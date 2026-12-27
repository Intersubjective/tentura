part of '_migrations.dart';

/// What the deadline sweep needs to tell silent contacts apart.
///
/// `beacon_field_seen.opened_at` is when the person first opened the item. The
/// default stamps every insert path; no path updates the row. Openings
/// recorded before this migration stay NULL: they prove that the item was
/// opened, but not when. The table is not tracked in Hasura.
///
/// `contact_edge_is_ordinary` is the part of m0427's eligibility that does not
/// change over an edge's life. The sweep also judges forwards as of a past
/// moment, where only the cancellation time differs.
final m0429 = Migration('0429', [
  '''
ALTER TABLE public.beacon_field_seen
    ADD COLUMN opened_at timestamp with time zone
''',
  '''
ALTER TABLE public.beacon_field_seen
    ALTER COLUMN opened_at SET DEFAULT now()
''',
  r'''
CREATE FUNCTION public.contact_edge_is_ordinary(e public.beacon_forward_edge) RETURNS boolean
    LANGUAGE sql STABLE
    AS $$
  SELECT e.contact_deadline_at IS NOT NULL
     AND NOT e.contact_sweep_exempt
     AND NOT EXISTS (SELECT 1 FROM public.author_invite_edge i
                     WHERE i.forward_edge_id = e.id)
$$
''',
  r'''
CREATE OR REPLACE FUNCTION public.contact_edge_is_eligible(e public.beacon_forward_edge) RETURNS boolean
    LANGUAGE sql STABLE
    AS $$
  SELECT e.cancelled_at IS NULL AND public.contact_edge_is_ordinary(e)
$$
''',
]);
