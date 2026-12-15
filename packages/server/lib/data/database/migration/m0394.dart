part of '_migrations.dart';

/// The vote and the Connect receipt commit in the same transaction. Record
/// the transition, not just the current amount: a later reconnect is a new
/// vote. Leave existing rows unattributed rather than guessing ownership.
final m0394 = Migration('0394', [
  'ALTER TABLE public.vote_user ADD COLUMN connection_id uuid',
  r'''
CREATE FUNCTION public.vote_user_track_connection() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' OR OLD.amount <> NEW.amount THEN
    NEW.connection_id := CASE WHEN NEW.amount = 1 THEN gen_random_uuid() END;
    IF NEW.connection_id IS NOT NULL THEN
      PERFORM set_config('tentura.new_connection_id', NEW.connection_id::text, true);
    END IF;
  END IF;
  RETURN NEW;
END;
$$
''',
  '''
CREATE TRIGGER vote_user_track_connection_trg
BEFORE INSERT OR UPDATE OF amount ON public.vote_user
FOR EACH ROW EXECUTE FUNCTION public.vote_user_track_connection()
''',
]);
