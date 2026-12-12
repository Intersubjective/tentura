part of '_migrations.dart';

final m0375 = Migration('0375', [
  '''
CREATE TABLE public.contact_check_cache (
  owner_id text NOT NULL REFERENCES public."user" (id) ON DELETE CASCADE,
  match_hmac bytea NOT NULL CHECK (octet_length(match_hmac) = 32),
  result boolean NOT NULL,
  checked_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  PRIMARY KEY (owner_id, match_hmac)
)
''',
  '''
ALTER TABLE public.phantom_import_chunk
  ADD COLUMN checked_email_masks integer[],
  ADD CHECK (
    cardinality(checked_email_masks) = cardinality(created_ids)
    AND array_position(checked_email_masks, NULL) IS NULL
    AND 0 <= ALL (checked_email_masks)
  )
''',
]);
