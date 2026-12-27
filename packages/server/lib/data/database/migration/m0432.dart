part of '_migrations.dart';

/// Tells the viewer's sessions to read their quiet forwards again.
///
/// The tables themselves send the hint, so whatever changes them (an answer, a
/// contact that reaches the threshold, an Undo, the end of a quiet) hints once
/// it is committed and nothing else has to remember to. The hint goes to the
/// viewer alone and says neither what changed nor why.
final m0432 = Migration('0432', [
  // A quiet under a manual one comes and goes unseen: nothing the viewer reads
  // changes. Postgres sends equal hints of one transaction once.
  r'''
CREATE FUNCTION public.quiet_forward_notify() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
  _row record;
BEGIN
  _row := CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  IF TG_TABLE_NAME <> 'quiet_forward_timed'
     OR NOT EXISTS (SELECT 1 FROM public.quiet_forward_manual
                    WHERE viewer_id = _row.viewer_id
                      AND sender_id = _row.sender_id) THEN
    PERFORM public.emit_realtime_entity_change(
      'contact', _row.sender_id, 'update', ARRAY[_row.viewer_id]);
  END IF;
  RETURN NULL;
END;
$$
''',
  for (final table in [
    'quiet_forward_offer',
    'quiet_forward_timed',
    'quiet_forward_manual',
  ])
    '''
CREATE TRIGGER quiet_forward_notify
AFTER INSERT OR DELETE ON public.$table
FOR EACH ROW EXECUTE FUNCTION public.quiet_forward_notify()
''',

  // "Quiet automatically". Saving the same choice again changes nothing.
  r'''
CREATE FUNCTION public.quiet_forward_notify_preference() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF TG_OP = 'INSERT'
     OR OLD.noisy_wall_enabled IS DISTINCT FROM NEW.noisy_wall_enabled THEN
    PERFORM public.emit_realtime_entity_change(
      'contact', NEW.user_id, 'update', ARRAY[NEW.user_id]);
  END IF;
  RETURN NULL;
END;
$$
''',
  '''
CREATE TRIGGER quiet_forward_notify_preference
AFTER INSERT OR UPDATE ON public.user_trust_preference
FOR EACH ROW EXECUTE FUNCTION public.quiet_forward_notify_preference()
''',

  // m0431 body without its own hint.
  r'''
CREATE OR REPLACE FUNCTION public.quiet_forward_expire(p_limit integer)
RETURNS integer
    LANGUAGE plpgsql
    AS $$
DECLARE
  _viewer text;
  _ended record;
  _viewers integer := 0;
BEGIN
  FOR _viewer IN
    SELECT DISTINCT viewer_id FROM public.quiet_forward_timed
    WHERE ends_at <= now() ORDER BY viewer_id LIMIT p_limit
  LOOP
    _viewers := _viewers + 1;
    PERFORM public.quiet_forward_lock(_viewer);
    FOR _ended IN
      DELETE FROM public.quiet_forward_timed
      WHERE viewer_id = _viewer AND ends_at <= now()
      RETURNING sender_id, kind, ends_at
    LOOP
      PERFORM public.quiet_forward_clear(
        _viewer, _ended.sender_id, _ended.kind, _ended.ends_at);
      PERFORM public.quiet_forward_reconcile(
        _viewer, _ended.sender_id, _ended.kind);
    END LOOP;
  END LOOP;
  RETURN _viewers;
END;
$$
''',
]);
