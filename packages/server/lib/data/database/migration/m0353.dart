part of '_migrations.dart';

/// Personal exclusions from the shared Field entries.
final m0353 = Migration('0353', [
  '''
CREATE TABLE public.phantom_viewer_hide (
  viewer_id text NOT NULL REFERENCES public."user" (id) ON DELETE CASCADE,
  phantom_id text NOT NULL REFERENCES public.phantom (id) ON DELETE CASCADE,
  PRIMARY KEY (viewer_id, phantom_id)
)
''',
  '''
CREATE INDEX phantom_viewer_hide_phantom_id_idx
ON public.phantom_viewer_hide (phantom_id)
''',
  '''
CREATE TRIGGER assert_owner_scope
BEFORE INSERT OR UPDATE ON public.phantom_viewer_hide
FOR EACH ROW EXECUTE FUNCTION public.assert_owner_scope('viewer_id')
''',
]);
