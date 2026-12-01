part of '_migrations.dart';

final m0354 = Migration('0354', [
  '''
CREATE TABLE public.phantom_shared_copy (
  viewer_id text NOT NULL REFERENCES public."user" (id) ON DELETE CASCADE,
  source_id text NOT NULL REFERENCES public.phantom (id) ON DELETE CASCADE,
  copy_id text NOT NULL REFERENCES public.phantom (id) ON DELETE CASCADE,
  PRIMARY KEY (viewer_id, source_id),
  CHECK (source_id <> copy_id)
)
''',
  '''
CREATE INDEX phantom_shared_copy_source_idx ON public.phantom_shared_copy (source_id)
''',
  '''
CREATE INDEX phantom_shared_copy_copy_idx ON public.phantom_shared_copy (copy_id)
''',
  '''
CREATE TABLE public.phantom_removal_request (
  phantom_id text NOT NULL REFERENCES public.phantom (id) ON DELETE CASCADE,
  asker_id text NOT NULL REFERENCES public."user" (id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (phantom_id, asker_id)
)
''',
  '''
CREATE INDEX phantom_removal_request_asker_idx
ON public.phantom_removal_request (asker_id)
''',
  '''
CREATE TABLE public.phantom_removal_request_quota (
  asker_id text PRIMARY KEY REFERENCES public."user" (id) ON DELETE CASCADE,
  window_start timestamptz NOT NULL,
  request_count integer NOT NULL CHECK (request_count > 0)
)
''',
  for (final (table, owner) in [
    ('phantom_shared_copy', 'viewer_id'),
    ('phantom_removal_request', 'asker_id'),
    ('phantom_removal_request_quota', 'asker_id'),
  ])
    '''
CREATE TRIGGER assert_owner_scope
BEFORE INSERT OR UPDATE ON public.$table
FOR EACH ROW EXECUTE FUNCTION public.assert_owner_scope('$owner')
''',
]);
