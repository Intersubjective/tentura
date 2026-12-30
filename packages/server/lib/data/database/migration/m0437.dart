part of '_migrations.dart';

/// Private Dashboard state. Existing sessions initialize it on first use.
final m0437 = Migration('0437', [
  '''
CREATE TABLE public.dashboard_activation (
  viewer_id text PRIMARY KEY REFERENCES public."user"(id) ON DELETE CASCADE,
  activated_at timestamptz NOT NULL DEFAULT clock_timestamp()
)
''',
  '''
CREATE TABLE public.dashboard_event_read (
  viewer_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  beacon_id text NOT NULL REFERENCES public.beacon(id) ON DELETE CASCADE,
  event_key text NOT NULL,
  operation_id text NOT NULL,
  read_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (viewer_id, event_key)
)
''',
  '''
CREATE INDEX dashboard_event_read__beacon_id
ON public.dashboard_event_read (beacon_id)
''',
  r'''
CREATE FUNCTION public.ensure_dashboard_activation(p_viewer_id text)
RETURNS timestamptz LANGUAGE plpgsql VOLATILE AS $$
DECLARE
  activation timestamptz;
BEGIN
  SELECT activated_at INTO activation FROM public.dashboard_activation
  WHERE viewer_id = p_viewer_id;
  IF FOUND THEN
    RETURN activation;
  END IF;

  INSERT INTO public.dashboard_activation (viewer_id) VALUES (p_viewer_id)
  ON CONFLICT (viewer_id) DO NOTHING
  RETURNING activated_at INTO activation;
  IF NOT FOUND THEN
    -- At read committed this new statement sees the concurrent winner. Do not
    -- use a no-op UPDATE to retrieve it: the existing activation is immutable.
    SELECT activated_at INTO STRICT activation FROM public.dashboard_activation
    WHERE viewer_id = p_viewer_id;
  END IF;
  RETURN activation;
END;
$$
''',
  r'''
CREATE FUNCTION public.initialize_dashboard_on_session_insert()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  PERFORM public.ensure_dashboard_activation(NEW.account_id);
  RETURN NEW;
END;
$$
''',
  '''
CREATE TRIGGER initialize_dashboard_on_session_insert
AFTER INSERT ON public.account_session
FOR EACH ROW EXECUTE FUNCTION public.initialize_dashboard_on_session_insert()
''',
]);
