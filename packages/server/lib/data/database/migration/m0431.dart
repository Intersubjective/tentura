part of '_migrations.dart';

/// Quiet forwards: once the forwards of one sender keep going unnoticed, the
/// viewer is asked whether to deliver them quietly or, with "quiet
/// automatically" on (`user_trust_preference`), they are quieted at once.
///
/// A plain dismissal arrives through Hasura and most answers through triggers,
/// so the rule lives in the database and nowhere else:
/// `quiet_forward_threshold_reached` decides, `quiet_forward_reconcile` acts,
/// and every change of a contact runs them in its own transaction.
///
/// Everything here is private to the viewer and tracked by Hasura nowhere.
/// `quiet_delivery` is a column of a tracked table; no role may select it.
///
/// Cutover: whether a stored «can't help» (2) was an answer or a Post being
/// left cannot be told, so outcomes 2 from before this migration count for
/// nothing. The upgrade itself asks and quiets nothing.
final m0431 = Migration('0431', [
  '''
ALTER TABLE public.beacon_forward_edge
    ADD COLUMN quiet_delivery boolean DEFAULT false NOT NULL
''',
  r'''
CREATE FUNCTION public.reject_quiet_delivery_change() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  RAISE EXCEPTION 'quiet_delivery is written with the forward and never changes';
END;
$$
''',
  '''
CREATE TRIGGER beacon_forward_edge_quiet_delivery_immutable
BEFORE UPDATE ON public.beacon_forward_edge
FOR EACH ROW
WHEN (OLD.quiet_delivery IS DISTINCT FROM NEW.quiet_delivery)
EXECUTE FUNCTION public.reject_quiet_delivery_change()
''',

  // Which outcomes 2 are the viewer's own «Can't help». A table of its own for
  // the same reason as `author_invite_edge` (m0428).
  '''
CREATE TABLE public.contact_cant_help_answer (
  forward_edge_id text PRIMARY KEY
    REFERENCES public.beacon_forward_edge(id) ON DELETE CASCADE
)
''',

  // A pending question; answering or withdrawing it deletes the row.
  '''
CREATE TABLE public.quiet_forward_offer (
  viewer_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  sender_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  kind smallint NOT NULL,
  id text DEFAULT gen_random_uuid()::text NOT NULL UNIQUE,
  PRIMARY KEY (viewer_id, sender_id, kind)
)
''',
  // A quiet that ends by itself: accepted when it has an offer, else automatic.
  '''
CREATE TABLE public.quiet_forward_timed (
  viewer_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  sender_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  kind smallint NOT NULL,
  offer_id text UNIQUE,
  started_at timestamp with time zone NOT NULL,
  ends_at timestamp with time zone NOT NULL CHECK (ends_at > started_at),
  PRIMARY KEY (viewer_id, sender_id, kind)
)
''',
  '''
CREATE INDEX quiet_forward_timed_ends_at
  ON public.quiet_forward_timed (ends_at)
''',
  // The viewer's own quiet, for both kinds and without an end. It covers a
  // timed one without removing it, so taking it back uncovers that again.
  '''
CREATE TABLE public.quiet_forward_manual (
  viewer_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  sender_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  change_id text DEFAULT gen_random_uuid()::text NOT NULL UNIQUE,
  started_at timestamp with time zone DEFAULT now() NOT NULL,
  PRIMARY KEY (viewer_id, sender_id)
)
''',
  // Never ask about this sender again.
  '''
CREATE TABLE public.quiet_forward_refusal (
  viewer_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  sender_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  PRIMARY KEY (viewer_id, sender_id)
)
''',
  // Nothing up to this moment counts any more.
  '''
CREATE TABLE public.quiet_forward_reset (
  viewer_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  sender_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  kind smallint NOT NULL,
  reset_at timestamp with time zone NOT NULL,
  PRIMARY KEY (viewer_id, sender_id, kind)
)
''',
  '''
REVOKE ALL ON public.contact_cant_help_answer, public.quiet_forward_offer,
  public.quiet_forward_timed, public.quiet_forward_manual,
  public.quiet_forward_refusal, public.quiet_forward_reset
  FROM PUBLIC
''',

  // Every reader-then-writer of one viewer's quiet state takes this first.
  // Whoever locks several viewers does so in the order of their ids.
  r'''
CREATE FUNCTION public.quiet_forward_lock(p_viewer text) RETURNS void
    LANGUAGE sql
    AS $$
  SELECT pg_advisory_xact_lock(
    hashtextextended('quiet_forward:' || p_viewer, 0))
$$
''',

  // The rule: three misses in a row, or two «Not for me», no more than 28 days
  // from the first to the last. Signals are ordered by when they happened (a
  // decision's own time, a silence's deadline), then by edge id. The silences
  // about forwards delivered on one UTC day are one miss. An answer clears
  // everything before it, and a reset does the same; both also forgive the
  // later silence about a forward delivered before them.
  //
  // `p_until` answers for a moment in the past.
  r'''
CREATE FUNCTION public.quiet_forward_threshold_reached(
  p_viewer text, p_sender text, p_kind smallint,
  p_until timestamp with time zone DEFAULT 'infinity') RETURNS boolean
    LANGUAGE sql STABLE
    AS $$
  WITH contact AS (
    SELECT e.id, e.created_at, e.quiet_delivery, e.contact_outcome AS outcome,
      CASE WHEN e.contact_outcome IN (6, 7) THEN e.contact_deadline_at
           ELSE e.contact_resolved_at END AS at
    FROM public.beacon_forward_edge e
    JOIN public.beacon b ON b.id = e.beacon_id
    WHERE e.recipient_id = p_viewer AND e.sender_id = p_sender
      AND b.kind = p_kind
      AND e.contact_outcome IN (1, 2, 4, 5, 6, 7)
      AND public.contact_edge_is_eligible(e)
  ), signal AS (
    SELECT * FROM contact WHERE at <= p_until
  ), answer AS (
    SELECT s.at, s.id FROM signal s
    WHERE s.outcome = 1
       OR (s.outcome = 2 AND EXISTS (
             SELECT 1 FROM public.contact_cant_help_answer c
             WHERE c.forward_edge_id = s.id))
    ORDER BY s.at DESC, s.id DESC
    LIMIT 1
  ), miss AS (
    SELECT s.* FROM signal s
    WHERE s.outcome IN (4, 5, 6, 7) AND NOT s.quiet_delivery
      AND NOT EXISTS (
        SELECT 1 FROM answer a
        WHERE (s.at, s.id) < (a.at, a.id)
           OR (s.outcome IN (6, 7) AND s.created_at <= a.at))
      AND NOT EXISTS (
        SELECT 1 FROM public.quiet_forward_reset r
        WHERE r.viewer_id = p_viewer AND r.sender_id = p_sender
          AND r.kind = p_kind
          AND (s.at <= r.reset_at
               OR (s.outcome IN (6, 7) AND s.created_at <= r.reset_at)))
  ), counted AS (
    SELECT id, at, outcome FROM miss WHERE outcome IN (4, 5)
    UNION ALL
    (SELECT DISTINCT ON ((created_at AT TIME ZONE 'UTC')::date) id, at, outcome
     FROM miss WHERE outcome IN (6, 7)
     ORDER BY (created_at AT TIME ZONE 'UTC')::date, at, id)
  )
  SELECT EXISTS (
      SELECT 1 FROM (
        SELECT at - lag(at, 2) OVER (ORDER BY at, id) AS span FROM counted) t
      WHERE t.span <= interval '28 days')
    OR EXISTS (
      SELECT 1 FROM (
        SELECT at - lag(at) OVER (ORDER BY at, id) AS span
        FROM counted WHERE outcome = 5) t
      WHERE t.span <= interval '28 days')
$$
''',
  r'''
CREATE FUNCTION public.quiet_forward_clear(
  p_viewer text, p_sender text, p_kind smallint,
  p_at timestamp with time zone) RETURNS void
    LANGUAGE sql
    AS $$
  INSERT INTO public.quiet_forward_reset AS r
    (viewer_id, sender_id, kind, reset_at)
  VALUES (p_viewer, p_sender, p_kind, p_at)
  ON CONFLICT (viewer_id, sender_id, kind)
  DO UPDATE SET reset_at = greatest(r.reset_at, EXCLUDED.reset_at)
$$
''',
  // Hours, not days: a day of a time zone with summer time is not always 24.
  r'''
CREATE FUNCTION public.quiet_forward_begin(
  p_viewer text, p_sender text, p_kind smallint, p_offer text) RETURNS void
    LANGUAGE sql
    AS $$
  INSERT INTO public.quiet_forward_timed
    (viewer_id, sender_id, kind, offer_id, started_at, ends_at)
  VALUES (p_viewer, p_sender, p_kind, p_offer, now(),
          now() + interval '336 hours')
$$
''',

  // Brings the question and the quiet in line with the contacts as they are
  // now; the caller holds the viewer's lock. A quiet outlives its evidence,
  // except when `p_undone`: an automatic one that was not due even when it
  // began, now that a removal was taken back, goes with that removal.
  r'''
CREATE FUNCTION public.quiet_forward_reconcile(
  p_viewer text, p_sender text, p_kind smallint,
  p_undone boolean DEFAULT false) RETURNS void
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF NOT public.quiet_forward_threshold_reached(p_viewer, p_sender, p_kind) THEN
    DELETE FROM public.quiet_forward_offer
    WHERE viewer_id = p_viewer AND sender_id = p_sender AND kind = p_kind;
    IF p_undone THEN
      DELETE FROM public.quiet_forward_timed t
      WHERE viewer_id = p_viewer AND sender_id = p_sender AND kind = p_kind
        AND offer_id IS NULL
        AND NOT public.quiet_forward_threshold_reached(
          p_viewer, p_sender, p_kind, t.started_at);
    END IF;
  ELSIF EXISTS (SELECT 1 FROM public.quiet_forward_timed
                WHERE viewer_id = p_viewer AND sender_id = p_sender
                  AND kind = p_kind)
     OR EXISTS (SELECT 1 FROM public.quiet_forward_manual
                WHERE viewer_id = p_viewer AND sender_id = p_sender) THEN
    RETURN;
  ELSIF EXISTS (SELECT 1 FROM public.user_trust_preference
                WHERE user_id = p_viewer AND noisy_wall_enabled) THEN
    PERFORM public.quiet_forward_begin(p_viewer, p_sender, p_kind, NULL);
  ELSIF NOT EXISTS (SELECT 1 FROM public.quiet_forward_refusal
                    WHERE viewer_id = p_viewer AND sender_id = p_sender) THEN
    INSERT INTO public.quiet_forward_offer (viewer_id, sender_id, kind)
    VALUES (p_viewer, p_sender, p_kind)
    ON CONFLICT (viewer_id, sender_id, kind) DO NOTHING;
  END IF;
END;
$$
''',

  // Once per statement, so that a sweep of many contacts locks their viewers
  // in one order. An engagement also ends a timed quiet, unless a manual one
  // covers it. Transition tables rule out a column list and a WHEN clause.
  r'''
CREATE FUNCTION public.quiet_forward_on_contact_change() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
  _c record;
BEGIN
  FOR _c IN
    SELECT e.recipient_id AS viewer, e.sender_id AS sender, b.kind,
      bool_or(n.contact_outcome = 1
              AND o.contact_outcome IS DISTINCT FROM 1) AS engaged,
      bool_or(o.contact_outcome IN (4, 5)
              AND coalesce(n.contact_outcome, 0) NOT IN (1, 2, 4, 5)) AS undone
    FROM new_edges n
    JOIN old_edges o ON o.id = n.id
    JOIN public.beacon_forward_edge e ON e.id = n.id
    JOIN public.beacon b ON b.id = e.beacon_id
    WHERE (o.contact_outcome IS DISTINCT FROM n.contact_outcome
           OR o.cancelled_at IS DISTINCT FROM n.cancelled_at)
      AND public.contact_edge_is_ordinary(e)
    GROUP BY e.recipient_id, e.sender_id, b.kind
    ORDER BY e.recipient_id, e.sender_id, b.kind
  LOOP
    PERFORM public.quiet_forward_lock(_c.viewer);
    IF _c.engaged THEN
      DELETE FROM public.quiet_forward_timed t
      WHERE t.viewer_id = _c.viewer AND t.sender_id = _c.sender
        AND t.kind = _c.kind
        AND NOT EXISTS (
          SELECT 1 FROM public.quiet_forward_manual m
          WHERE m.viewer_id = t.viewer_id AND m.sender_id = t.sender_id);
    END IF;
    PERFORM public.quiet_forward_reconcile(
      _c.viewer, _c.sender, _c.kind, _c.undone);
  END LOOP;
  RETURN NULL;
END;
$$
''',
  '''
CREATE TRIGGER quiet_forward_on_contact_change
AFTER UPDATE ON public.beacon_forward_edge
REFERENCING OLD TABLE AS old_edges NEW TABLE AS new_edges
FOR EACH STATEMENT EXECUTE FUNCTION public.quiet_forward_on_contact_change()
''',

  // A forward reused for an author invitation stops being evidence.
  r'''
CREATE FUNCTION public.quiet_forward_on_invitation() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
  _c record;
BEGIN
  SELECT e.recipient_id AS viewer, e.sender_id AS sender, b.kind INTO _c
  FROM public.beacon_forward_edge e
  JOIN public.beacon b ON b.id = e.beacon_id
  WHERE e.id = NEW.forward_edge_id;
  PERFORM public.quiet_forward_lock(_c.viewer);
  PERFORM public.quiet_forward_reconcile(_c.viewer, _c.sender, _c.kind);
  RETURN NULL;
END;
$$
''',
  '''
CREATE TRIGGER quiet_forward_on_invitation
AFTER INSERT ON public.author_invite_edge
FOR EACH ROW EXECUTE FUNCTION public.quiet_forward_on_invitation()
''',

  // Switching "quiet automatically" on says yes to every pending question.
  r'''
CREATE FUNCTION public.quiet_forward_on_automatic() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
  _offer record;
BEGIN
  PERFORM public.quiet_forward_lock(NEW.user_id);
  FOR _offer IN
    DELETE FROM public.quiet_forward_offer WHERE viewer_id = NEW.user_id
    RETURNING sender_id, kind
  LOOP
    PERFORM public.quiet_forward_begin(
      NEW.user_id, _offer.sender_id, _offer.kind, NULL);
  END LOOP;
  RETURN NULL;
END;
$$
''',
  '''
CREATE TRIGGER quiet_forward_on_automatic
AFTER INSERT OR UPDATE ON public.user_trust_preference
FOR EACH ROW WHEN (NEW.noisy_wall_enabled)
EXECUTE FUNCTION public.quiet_forward_on_automatic()
''',

  // Ends the quiets whose time is over, for at most `p_limit` viewers, and
  // returns for how many. What the viewer has done since the end counts, so
  // the rule runs again. A quiet under a manual one ends without a hint:
  // nothing the viewer can see changes.
  r'''
CREATE FUNCTION public.quiet_forward_expire(p_limit integer) RETURNS integer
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
      IF NOT EXISTS (SELECT 1 FROM public.quiet_forward_manual
                     WHERE viewer_id = _viewer
                       AND sender_id = _ended.sender_id) THEN
        PERFORM public.emit_realtime_entity_change(
          'contact', _ended.sender_id, 'update', ARRAY[_viewer]);
      END IF;
    END LOOP;
  END LOOP;
  RETURN _viewers;
END;
$$
''',

  // m0430 body; `p_is_answer` tells the viewer's own «Can't help» from leaving
  // a Post. Both are one statement, so the rule already sees which it was.
  'DROP FUNCTION public.contact_record_cant_help(text, text)',
  r'''
CREATE FUNCTION public.contact_record_cant_help(
  p_beacon text, p_user text, p_is_answer boolean) RETURNS boolean
    LANGUAGE plpgsql
    AS $$
DECLARE
  _status smallint;
BEGIN
  SELECT i.status INTO _status FROM public.inbox_item i
  WHERE i.beacon_id = p_beacon AND i.user_id = p_user
  FOR UPDATE;
  IF coalesce(_status, 2) = 2
     AND NOT EXISTS (
       SELECT 1 FROM public.beacon_forward_edge e
       WHERE e.beacon_id = p_beacon AND e.recipient_id = p_user
         AND public.contact_edge_is_eligible(e)
         AND e.contact_outcome IN (4, 5)) THEN
    RETURN false;
  END IF;
  WITH recorded AS (
    UPDATE public.beacon_forward_edge e
    SET contact_outcome = 2, contact_resolved_at = now()
    WHERE e.beacon_id = p_beacon
      AND e.recipient_id = p_user
      AND public.contact_edge_is_eligible(e)
      AND (e.contact_resolved_at IS NULL OR e.contact_outcome BETWEEN 3 AND 8)
    RETURNING e.id
  )
  INSERT INTO public.contact_cant_help_answer (forward_edge_id)
  SELECT id FROM recorded WHERE p_is_answer
  ON CONFLICT (forward_edge_id) DO NOTHING;
  IF _status = 2 THEN
    UPDATE public.inbox_item i SET tombstone_dismissed_at = NULL
    WHERE i.beacon_id = p_beacon AND i.user_id = p_user
      AND public.inbox_item_is_removed(i);
  END IF;
  RETURN true;
END;
$$
''',
]);
