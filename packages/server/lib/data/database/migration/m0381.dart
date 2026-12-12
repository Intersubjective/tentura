part of '_migrations.dart';

/// Private labels stay on the original phantom, outside capability evidence.
final m0381 = Migration('0381', [
  // The composite reference prevents labeling a phantom under another owner.
  '''
ALTER TABLE public.phantom ADD UNIQUE (owner_id, id)
''',
  '''
CREATE TABLE public.phantom_capability_label (
  owner_id text NOT NULL,
  phantom_id text NOT NULL,
  tag_slug text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (phantom_id, tag_slug),
  FOREIGN KEY (owner_id, phantom_id)
    REFERENCES public.phantom (owner_id, id) ON DELETE CASCADE
)
''',
  '''
CREATE TRIGGER assert_owner_scope
BEFORE INSERT OR UPDATE ON public.phantom_capability_label
FOR EACH ROW EXECUTE FUNCTION public.assert_owner_scope('owner_id')
''',
]);
