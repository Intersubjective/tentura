part of '_migrations.dart';

/// Existing hides are permanent. Only Requests have a term and a participation
/// restriction; a pending offer alone does not make someone a room participant.
final m0446 = Migration('0446', [
  'ALTER TABLE public.field_hidden ADD COLUMN expires_at timestamptz',
  r'''
CREATE FUNCTION public.field_room_participant(p_viewer text, p_target text)
RETURNS boolean LANGUAGE sql STABLE AS $$
SELECT EXISTS (
  SELECT 1 FROM public.beacon_participant bp
  WHERE bp.beacon_id = p_target AND bp.user_id = p_viewer
    AND (bp.role = 1 OR bp.room_access = 3)
)
$$
''',
  r'''
CREATE FUNCTION public.field_can_hide(p_viewer text, p_kind integer, p_target text, p_author text)
RETURNS boolean LANGUAGE sql STABLE AS $$
SELECT p_kind <> 0 OR (p_viewer <> p_author AND NOT public.field_room_participant(p_viewer, p_target))
$$
''',
  '''
DELETE FROM public.field_hidden h USING public.beacon b
WHERE h.target_kind = 0 AND b.id = h.target_id AND b.kind = h.target_kind
  AND NOT public.field_can_hide(h.viewer_id, b.kind, b.id, b.user_id)
''',
  // Reuse m0292's addressed-event checks, including forward cancellation.
  '''
ALTER FUNCTION public.field_hide_is_effective(text, integer, text, timestamptz)
RENAME TO field_hide_has_no_later_event
''',
  r'''
CREATE FUNCTION public.field_hide_is_effective(
  p_viewer text, p_kind integer, p_target text, p_hidden_at timestamptz, p_expires_at timestamptz
) RETURNS boolean LANGUAGE sql STABLE AS $$
SELECT (p_expires_at IS NULL OR p_expires_at > now())
  -- Admission may have started before the hide and committed after it.
  AND (p_kind <> 0 OR NOT public.field_room_participant(p_viewer, p_target))
  AND public.field_hide_has_no_later_event(p_viewer, p_kind, p_target, p_hidden_at)
$$
''',
  r'''
CREATE OR REPLACE FUNCTION public.field_item_hidden(p_viewer text, p_kind integer, p_target text)
RETURNS boolean LANGUAGE sql STABLE AS $$
SELECT EXISTS (
  SELECT 1 FROM public.field_hidden h
  WHERE h.viewer_id = p_viewer AND h.target_kind = p_kind AND h.target_id = p_target
    AND public.field_hide_is_effective(p_viewer, p_kind, p_target, h.hidden_at, h.expires_at)
)
$$
''',
]);
