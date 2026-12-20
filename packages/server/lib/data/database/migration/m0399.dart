part of '_migrations.dart';

/// A manual link waits for the account's answer: the proposal names the entry
/// and gets its merge only when the account confirms.
final m0399 = Migration('0399', [
  'ALTER TABLE public.phantom_link_proposal ADD COLUMN phantom_id text',
  '''
UPDATE public.phantom_link_proposal AS proposal
SET phantom_id = m.phantom_id
FROM public.phantom_merge AS m
WHERE m.id = proposal.merge_id
''',
  '''
ALTER TABLE public.phantom_link_proposal
  ALTER COLUMN phantom_id SET NOT NULL,
  ALTER COLUMN merge_id DROP NOT NULL,
  ADD FOREIGN KEY (owner_id, phantom_id)
    REFERENCES public.phantom (owner_id, id) ON DELETE CASCADE,
  ADD CHECK (state <> 'confirmed' OR merge_id IS NOT NULL)
''',
  '''
CREATE UNIQUE INDEX phantom_link_proposal_one_pending_per_phantom
  ON public.phantom_link_proposal (owner_id, phantom_id)
  WHERE state = 'pending'
''',
]);
