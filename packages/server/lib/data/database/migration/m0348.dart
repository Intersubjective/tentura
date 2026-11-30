part of '_migrations.dart';

/// Author-private suggestions retain the original endpoint IDs through merges.
final m0348 = Migration('0348', [
  '''
CREATE TABLE public.phantom_tie (
  id text PRIMARY KEY,
  author_id text NOT NULL REFERENCES public."user" (id) ON DELETE CASCADE,
  from_user_id text REFERENCES public."user" (id) ON DELETE CASCADE,
  from_phantom_id text REFERENCES public.phantom (id) ON DELETE CASCADE,
  to_user_id text REFERENCES public."user" (id) ON DELETE CASCADE,
  to_phantom_id text REFERENCES public.phantom (id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('know_each_other', 'from_vouches_to', 'to_vouches_from')),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (num_nonnulls(from_user_id, from_phantom_id) = 1),
  CHECK (num_nonnulls(to_user_id, to_phantom_id) = 1),
  CHECK (from_phantom_id IS NOT NULL OR to_phantom_id IS NOT NULL),
  CHECK (from_user_id = author_id),
  CONSTRAINT phantom_tie_author_ends_kind_key UNIQUE NULLS NOT DISTINCT
    (author_id, from_user_id, from_phantom_id, to_user_id, to_phantom_id, kind)
)
''',
  for (final end in const [
    'from_user_id',
    'from_phantom_id',
    'to_user_id',
    'to_phantom_id',
  ])
    '''
CREATE INDEX phantom_tie_${end}_idx ON public.phantom_tie ($end)
WHERE $end IS NOT NULL
''',
  '''
CREATE TRIGGER assert_owner_scope
BEFORE INSERT OR UPDATE ON public.phantom_tie
FOR EACH ROW EXECUTE FUNCTION public.assert_owner_scope('author_id')
''',
]);
