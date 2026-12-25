part of '_migrations.dart';

/// Contact outcomes tell the recipient's actions apart (codes: Dart enum
/// `ContactOutcome`). A plain dismissal of an ordinary forward is now
/// `removed` (4), not `can't help` (2). An explicit «Can't help» records its
/// own outcome through `contact_record_cant_help` BEFORE it writes the inbox
/// status, so the status trigger never has to guess the action.
///
/// `author_invite_edge` is the edge's provenance. The invite row is inserted
/// after its edge, so the fact is stored with the edge itself. It has a table
/// of its own because Hasura tracks `beacon_forward_edge` and must not serve
/// it.
///
/// Outcomes are private: an update that changes nothing else sends no
/// `forward` realtime hint.
final m0427 = Migration('0427', [
  '''
CREATE TABLE public.author_invite_edge (
  forward_edge_id text PRIMARY KEY
    REFERENCES public.beacon_forward_edge(id) ON DELETE CASCADE
)
''',
  'REVOKE ALL ON public.author_invite_edge FROM PUBLIC',
  '''
INSERT INTO public.author_invite_edge (forward_edge_id)
SELECT DISTINCT forward_edge_id FROM public.beacon_author_invite
WHERE forward_edge_id IS NOT NULL
''',
  'DROP TRIGGER forward_entity_notify ON public.beacon_forward_edge',
  '''
CREATE TRIGGER forward_entity_notify
AFTER INSERT ON public.beacon_forward_edge
FOR EACH ROW EXECUTE FUNCTION public.notify_entity_change('forward')
''',
  '''
CREATE TRIGGER forward_entity_update_notify
AFTER UPDATE ON public.beacon_forward_edge
FOR EACH ROW
WHEN ((to_jsonb(OLD) - '{contact_outcome,contact_resolved_at}'::text[])
      IS DISTINCT FROM
      (to_jsonb(NEW) - '{contact_outcome,contact_resolved_at}'::text[]))
EXECUTE FUNCTION public.notify_entity_change('forward')
''',

  // The one definition of an edge whose recipient's private answer counts.
  // Only warm invitations are sweep-exempt, so an exempt edge is never
  // ordinary, whether or not an invite row links to it.
  r'''
CREATE FUNCTION public.contact_edge_is_eligible(e public.beacon_forward_edge) RETURNS boolean
    LANGUAGE sql STABLE
    AS $$
  SELECT e.contact_deadline_at IS NOT NULL
     AND e.cancelled_at IS NULL
     AND NOT e.contact_sweep_exempt
     AND NOT EXISTS (SELECT 1 FROM public.author_invite_edge i
                     WHERE i.forward_edge_id = e.id)
$$
''',

  // «Can't help» is a new answer unless the Request is already dismissed and
  // no contact was dismissed privately; then it only edits the note, and
  // false is returned. The inbox row is locked before the edges, in the order
  // a plain dismissal takes them.
  r'''
CREATE FUNCTION public.contact_record_cant_help(p_beacon text, p_user text) RETURNS boolean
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
  UPDATE public.beacon_forward_edge e
  SET contact_outcome = 2, contact_resolved_at = now()
  WHERE e.beacon_id = p_beacon
    AND e.recipient_id = p_user
    AND public.contact_edge_is_eligible(e)
    AND (e.contact_resolved_at IS NULL OR e.contact_outcome BETWEEN 3 AND 8);
  RETURN true;
END;
$$
''',

  // A dismissal with no recorded answer: `removed` for an ordinary forward,
  // `can't help` for an author invitation.
  r'''
CREATE OR REPLACE FUNCTION public.contact_inbox_on_decline() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  UPDATE public.beacon_forward_edge e
  SET contact_outcome =
        CASE WHEN public.contact_edge_is_eligible(e) THEN 4 ELSE 2 END,
      contact_resolved_at = now()
  WHERE e.beacon_id = NEW.beacon_id
    AND e.recipient_id = NEW.user_id
    AND e.contact_deadline_at IS NOT NULL
    AND e.cancelled_at IS NULL
    AND (e.contact_resolved_at IS NULL
         OR e.contact_outcome IN (3, 6, 7, 8)
         OR (e.contact_outcome IN (4, 5)
             AND NOT public.contact_edge_is_eligible(e)));
  RETURN NULL;
END;
$$
''',

  // m0206 body; a late engagement now lifts every outcome but `can't help`.
  // `noisy` is retracted whatever the outcome is now: an ignored contact may
  // have been dismissed since.
  r'''
CREATE OR REPLACE FUNCTION public.contact_engage(p_beacon text, p_user text) RETURNS void
    LANGUAGE plpgsql
    AS $$
DECLARE
  _e record;
  _senders text[] := ARRAY[]::text[];
BEGIN
  FOR _e IN
    SELECT id, sender_id
    FROM public.beacon_forward_edge
    WHERE beacon_id = p_beacon
      AND recipient_id = p_user
      AND contact_deadline_at IS NOT NULL
      AND cancelled_at IS NULL
      AND (contact_resolved_at IS NULL OR contact_outcome BETWEEN 3 AND 8)
    ORDER BY id
    FOR UPDATE
  LOOP
    UPDATE public.trust_evidence SET retracted_at = now()
    WHERE source_key = 'contact:' || _e.id || ':noisy' AND retracted_at IS NULL;
    UPDATE public.beacon_forward_edge
    SET contact_outcome = 1, contact_resolved_at = now()
    WHERE id = _e.id;
    INSERT INTO public.trust_evidence
      (id, subject_user_id, object_user_id, kind, count, source_key, beacon_id)
    VALUES
      (gen_random_uuid()::text, p_user, _e.sender_id, 6, 1,
       'contact:' || _e.id || ':engaged', p_beacon)
    ON CONFLICT (source_key) DO UPDATE SET retracted_at = NULL;
    _senders := _senders || _e.sender_id;
  END LOOP;

  PERFORM public.trust_project_pair(p_user, s)
  FROM (SELECT DISTINCT unnest(_senders) AS s) q
  ORDER BY s;
END;
$$
''',
]);
