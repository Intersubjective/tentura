part of '_migrations.dart';

/// The author can now see the publication on the subject's profile too.
/// Keep the same anonymous profile hint and normal recipient scope as m0435,
/// without filtering out the author. No changes to stored decisions.
final m0443 = Migration('0443', [
  r'''
CREATE OR REPLACE FUNCTION public.notify_published_statements_change(
  p_subject_id text, p_author_id text
) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  actor text := current_setting('tentura.mutating_user_id', true);
BEGIN
  PERFORM set_config('tentura.mutating_user_id', '', true);
  PERFORM public.emit_realtime_entity_change(
    'profile', p_subject_id, 'update',
    public.realtime_subject_recipients(ARRAY[p_subject_id])
  );
  PERFORM set_config('tentura.mutating_user_id', COALESCE(actor, ''), true);
END
$$
''',
]);
