-- Populate a synthetic address book without applying the app's import
-- validation or deduplication. Eval inputs include malformed and repeated mail.
WITH entries AS (
  SELECT id, name, email, hash, version
  FROM jsonb_to_recordset(@contacts::jsonb)
    AS contact(id text, name text, email text, hash text, version smallint)
), new_phantoms AS (
  INSERT INTO public.phantom (id, owner_id, display_name)
  SELECT id, @owner, name FROM entries
  ON CONFLICT (id) DO NOTHING
  RETURNING id
)
INSERT INTO public.phantom_contact_point
  (phantom_id, kind, value, match_hmac, hmac_key_version)
SELECT p.id, 'email', e.email, decode(e.hash, 'hex'), e.version
FROM new_phantoms AS p JOIN entries AS e ON e.id = p.id
