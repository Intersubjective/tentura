part of '_migrations.dart';

/// Guarded removal of a forwarded item from Activity, and its Undo.
///
/// `forward_removal` is one decision of the recipient, with what it changed,
/// so that Undo restores that from here and never from the client.
/// `decision_revision` is the value of `attention_request_state` the removal
/// itself produced: any later decision moves it on and makes the removal stale.
/// Private to the server: neither table is tracked in Hasura.
final m0429 = Migration('0429', [
  '''
CREATE TABLE public.forward_removal (
  id text PRIMARY KEY,
  user_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  beacon_id text NOT NULL REFERENCES public.beacon(id) ON DELETE CASCADE,
  state text DEFAULT 'current' NOT NULL
    CHECK (state IN ('current', 'undone', 'superseded')),
  decision_revision integer NOT NULL,
  removed_at timestamp with time zone DEFAULT now() NOT NULL,
  prior_status smallint NOT NULL,
  prior_dismissed_at timestamp with time zone,
  prior_note text NOT NULL,
  written_note text NOT NULL,
  cleared_receipt_ids text[] DEFAULT '{}' NOT NULL
)
''',
  '''
CREATE UNIQUE INDEX forward_removal_one_current
  ON public.forward_removal (user_id, beacon_id) WHERE state = 'current'
''',
  '''
CREATE INDEX forward_removal_beacon_idx ON public.forward_removal (beacon_id)
''',
  '''
CREATE TABLE public.forward_removal_contact (
  removal_id text NOT NULL
    REFERENCES public.forward_removal(id) ON DELETE CASCADE,
  forward_edge_id text NOT NULL
    REFERENCES public.beacon_forward_edge(id) ON DELETE CASCADE,
  prior_outcome smallint,
  prior_resolved_at timestamp with time zone,
  PRIMARY KEY (removal_id, forward_edge_id)
)
''',
  '''
CREATE INDEX forward_removal_contact_edge_idx
  ON public.forward_removal_contact (forward_edge_id)
''',
  '''
REVOKE ALL ON public.forward_removal, public.forward_removal_contact
  FROM PUBLIC
''',

  // A removal hides its item through `tombstone_dismissed_at`. A later
  // decision, by whichever writer, is a new answer with its own row or card.
  // A dismissal of the row itself, one by one or by «Dismiss all», is not a
  // removal and keeps its own rules.
  r'''
CREATE FUNCTION public.inbox_item_is_removed(i public.inbox_item) RETURNS boolean
    LANGUAGE sql STABLE
    AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.forward_removal r
    WHERE r.user_id = i.user_id AND r.beacon_id = i.beacon_id
      AND r.removed_at = i.tombstone_dismissed_at)
$$
''',
  r'''
CREATE FUNCTION public.inbox_item_show_after_removal() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF public.inbox_item_is_removed(OLD) THEN
    NEW.tombstone_dismissed_at := NULL;
  END IF;
  RETURN NEW;
END;
$$
''',
  '''
CREATE TRIGGER inbox_item_show_after_removal_trg
BEFORE UPDATE OF status ON public.inbox_item
FOR EACH ROW
WHEN (OLD.status = 2 AND NEW.status <> 2
      AND NEW.tombstone_dismissed_at IS NOT DISTINCT FROM
          OLD.tombstone_dismissed_at)
EXECUTE FUNCTION public.inbox_item_show_after_removal()
''',

  // m0427 body; «Can't help» after a removal keeps status 2, so the
  // trigger above does not see it, and the answer gets its row back here.
  r'''
CREATE OR REPLACE FUNCTION public.contact_record_cant_help(p_beacon text, p_user text) RETURNS boolean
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
