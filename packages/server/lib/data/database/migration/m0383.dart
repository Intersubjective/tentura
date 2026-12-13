part of '_migrations.dart';

/// Private snapshots for undoing an assistant's atomic tag edit.
final m0383 = Migration('0383', [
  '''
CREATE TABLE public.person_tag_apply_undo (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id text NOT NULL REFERENCES public."user" (id) ON DELETE CASCADE,
  after_revision bigint NOT NULL,
  snapshot jsonb NOT NULL,
  created_ids text[] NOT NULL
)
''',
  '''
CREATE INDEX person_tag_apply_undo_owner_idx
ON public.person_tag_apply_undo (owner_id)
''',
]);
