part of '_migrations.dart';

/// Private, short-lived Dashboard selections. Items deliberately do not
/// reference live Requests: revocations affect delivery, not membership.
final m0438 = Migration('0438', [
  '''
CREATE TABLE public.dashboard_event_snapshot (
  selection text PRIMARY KEY DEFAULT gen_random_uuid()::text,
  viewer_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  expires_at timestamptz NOT NULL
)
''',
  '''
CREATE INDEX dashboard_event_snapshot_viewer
ON public.dashboard_event_snapshot (viewer_id, expires_at DESC)
''',
  '''
CREATE INDEX dashboard_event_snapshot_expiry
ON public.dashboard_event_snapshot (expires_at)
''',
  '''
CREATE TABLE public.dashboard_event_snapshot_item (
  selection text NOT NULL REFERENCES public.dashboard_event_snapshot ON DELETE CASCADE,
  position bigint NOT NULL,
  cursor_id text NOT NULL UNIQUE DEFAULT gen_random_uuid()::text,
  beacon_id text NOT NULL,
  created_at timestamptz NOT NULL,
  destination text,
  PRIMARY KEY (selection, position)
)
''',

  r'''
CREATE FUNCTION public.reserve_dashboard_snapshot(p_viewer text, ttl_seconds int, capacity int)
RETURNS text LANGUAGE plpgsql VOLATILE AS $$
DECLARE
  token text;
BEGIN
  -- Serialize writers for just this viewer. A waiting writer sees the
  -- previous reservation in the following read-committed statement.
  PERFORM 1 FROM public.dashboard_activation WHERE viewer_id = p_viewer FOR UPDATE;
  DELETE FROM public.dashboard_event_snapshot WHERE selection IN (
    SELECT selection FROM public.dashboard_event_snapshot
    WHERE viewer_id = p_viewer ORDER BY expires_at DESC, selection
    OFFSET (capacity - 1)
  );
  INSERT INTO public.dashboard_event_snapshot (viewer_id, expires_at)
  VALUES (p_viewer, clock_timestamp() + make_interval(secs => ttl_seconds))
  RETURNING selection INTO token;
  RETURN token;
END;
$$
''',
]);
