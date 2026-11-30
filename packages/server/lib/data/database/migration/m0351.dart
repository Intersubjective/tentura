part of '_migrations.dart';

/// A manual merge has one private proposal addressed to the linked account.
final m0351 = Migration('0351', [
  '''
CREATE TABLE public.phantom_link_proposal (
  id text PRIMARY KEY,
  merge_id text NOT NULL UNIQUE REFERENCES public.phantom_merge (id) ON DELETE CASCADE,
  owner_id text NOT NULL,
  user_id text NOT NULL,
  state text NOT NULL DEFAULT 'pending'
    CHECK (state IN ('pending', 'confirmed', 'rejected', 'withdrawn')),
  CHECK (owner_id <> user_id)
)
''',
  '''
CREATE INDEX phantom_link_proposal_pending_by_user
  ON public.phantom_link_proposal (user_id, id) WHERE state = 'pending'
''',
]);
