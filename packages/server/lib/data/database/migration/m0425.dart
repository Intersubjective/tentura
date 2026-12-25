part of '_migrations.dart';

/// Noisy forwards no longer create a negative weight: the projection is the
/// ban value, else the pair's own trust, else 0. Kind-7 evidence is still
/// recorded and folded, and `wall_d` stays in the table as a constant 0.
///
/// The recipient's noisy-wall preference no longer affects weights, so its
/// re-projection trigger goes away. Existing walls are lifted here and queued
/// for publication; bans keep their -1.
final m0425 = Migration('0425', [
  r'''
CREATE OR REPLACE FUNCTION public.trust_project_pair(p_subject text, p_object text) RETURNS void
    LANGUAGE plpgsql
    AS $$
DECLARE
  _t double precision;
  _eps double precision;
  _walls boolean;
  _target double precision;
  _prev double precision;
BEGIN
  PERFORM public.trust_pair_lock(p_subject, p_object);

  -- Noisy evidence is folded but never lowers the target.
  SELECT f.trust_w INTO _t
    FROM public.trust_fold_pair(p_subject, p_object) f;

  SELECT (c.value)::text::double precision INTO _eps
    FROM public.trust_config c WHERE c.key = 'epsilon';
  _eps := coalesce(_eps, 0.1);

  SELECT (c.value)::text::boolean INTO _walls
    FROM public.trust_config c WHERE c.key = 'wall_publish_enabled';

  _target := CASE
    WHEN EXISTS (SELECT 1 FROM public.user_block
                 WHERE blocker_id = p_subject AND blocked_id = p_object)
    THEN CASE WHEN coalesce(_walls, false) THEN -1 ELSE 0 END
    WHEN _t > 0 THEN _t
    ELSE 0
  END;

  INSERT INTO public.user_trust_edge (subject, object, trust_w, wall_d, target_w)
  VALUES (p_subject, p_object, _t, 0, _target)
  ON CONFLICT (subject, object) DO UPDATE SET
    trust_w = EXCLUDED.trust_w,
    wall_d = EXCLUDED.wall_d,
    target_w = EXCLUDED.target_w,
    created_at = CASE
      WHEN user_trust_edge.target_w <= 0 AND EXCLUDED.target_w > 0
        THEN now()
      ELSE user_trust_edge.created_at
    END,
    updated_at = now()
  RETURNING prev_sent_weight INTO _prev;
  _prev := coalesce(_prev, 0);

  IF _target = 0 AND _prev = 0 THEN
    DELETE FROM public.user_trust_edge
    WHERE subject = p_subject AND object = p_object;
  END IF;

  IF abs(_target - _prev) > _eps OR sign(_target) <> sign(_prev)
     OR (_target < 0 AND _target <> _prev) THEN
    INSERT INTO public.trust_publish_queue (subject_user_id, object_user_id)
    VALUES (p_subject, p_object)
    ON CONFLICT (subject_user_id, object_user_id)
      DO UPDATE SET next_attempt_at = now();
  END IF;
END;
$$
''',
  // Before the re-projection: a preference write still running the old trigger
  // holds pair locks, so wait for it while this migration holds none.
  '''
DROP TRIGGER user_trust_preference_reproject ON public.user_trust_preference
''',
  'DROP FUNCTION public.user_trust_preference_reproject()',
  'DROP FUNCTION public.trust_reproject_subject(text)',
  r'''
DO $$
DECLARE
  _pair record;
BEGIN
  FOR _pair IN
    SELECT subject, object FROM public.user_trust_edge
    WHERE wall_d > 0
    ORDER BY subject, object
  LOOP
    PERFORM public.trust_project_pair(_pair.subject, _pair.object);
  END LOOP;
END;
$$
''',
]);
