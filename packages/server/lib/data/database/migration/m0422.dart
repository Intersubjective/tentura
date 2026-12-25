part of '_migrations.dart';

/// Remembers who took a Request out of their Archived, so the automatic
/// archive of closed Requests leaves it alone. Only a direct delete counts:
/// the resurface triggers (m0386) delete from inside a trigger.
final m0422 = Migration('0422', [
  '''
CREATE TABLE public.beacon_auto_archive_exemption (
  user_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  beacon_id text NOT NULL REFERENCES public.beacon(id) ON DELETE CASCADE,
  PRIMARY KEY (user_id, beacon_id)
)
''',
  'REVOKE ALL ON public.beacon_auto_archive_exemption FROM PUBLIC',
  r'''
CREATE FUNCTION public.exempt_unarchived_from_auto_archive() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  -- A row removed because its Request or account is going needs no memory.
  INSERT INTO public.beacon_auto_archive_exemption (user_id, beacon_id)
  SELECT u.id, b.id FROM public."user" u, public.beacon b
  WHERE u.id = OLD.user_id AND b.id = OLD.beacon_id
  ON CONFLICT DO NOTHING;
  RETURN OLD;
END;
$$
''',
  '''
CREATE TRIGGER exempt_unarchived_from_auto_archive
AFTER DELETE ON public.beacon_archived
FOR EACH ROW WHEN (pg_trigger_depth() = 0)
EXECUTE FUNCTION public.exempt_unarchived_from_auto_archive()
''',
]);
