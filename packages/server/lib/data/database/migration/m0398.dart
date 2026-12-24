part of '_migrations.dart';

/// Stable private import identities. Keep the opaque input out of storage.
final m0398 = Migration('0398', [
  '''
CREATE TABLE public.phantom_client_key (
  owner_id text NOT NULL,
  key_digest text NOT NULL,
  phantom_id text NOT NULL UNIQUE,
  PRIMARY KEY (owner_id, key_digest),
  FOREIGN KEY (owner_id, phantom_id)
    REFERENCES public.phantom (owner_id, id) ON DELETE CASCADE
)
''',
  '''
CREATE TRIGGER assert_owner_scope
BEFORE INSERT OR UPDATE ON public.phantom_client_key
FOR EACH ROW EXECUTE FUNCTION public.assert_owner_scope('owner_id')
''',
]);
