part of '_migrations.dart';

final m0378 = Migration('0378', [
  // Retain only daily totals, independent of the accounts and grants.
  '''
CREATE TABLE public.dev_puppet_creation_day (
  utc_day date PRIMARY KEY,
  created integer NOT NULL CHECK (created > 0)
)
''',
  r'''
CREATE FUNCTION public.count_dev_puppet_creation() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO public.dev_puppet_creation_day (utc_day, created)
  VALUES ((NEW.created_at AT TIME ZONE 'UTC')::date, 1)
  ON CONFLICT (utc_day) DO UPDATE
    SET created = dev_puppet_creation_day.created + 1;
  RETURN NEW;
END;
$$
''',
  '''
CREATE TRIGGER count_dev_puppet_creation
AFTER INSERT ON public.dev_puppet
FOR EACH ROW EXECUTE FUNCTION public.count_dev_puppet_creation()
''',
  // Install the trigger first so its table lock covers the backfill.
  '''
INSERT INTO public.dev_puppet_creation_day (utc_day, created)
SELECT (created_at AT TIME ZONE 'UTC')::date, count(*)
FROM public.dev_puppet
GROUP BY 1
''',
]);
