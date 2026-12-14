part of '_migrations.dart';

/// One follow-up per committed merge. Do not reference the merge or phantom:
/// deletion must leave a pending lease able to finish as a no-op.
final m0384 = Migration('0384', [
  '''
CREATE TABLE public.phantom_merge_label_job (
  merge_id text PRIMARY KEY,
  phantom_id text NOT NULL,
  owner_id text NOT NULL REFERENCES public."user" (id) ON DELETE CASCADE,
  user_id text NOT NULL REFERENCES public."user" (id) ON DELETE CASCADE,
  state text NOT NULL DEFAULT 'queued' CHECK (state IN ('queued', 'done', 'failed')),
  attempts integer NOT NULL DEFAULT 0,
  lease_owner text,
  lease_until timestamptz,
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  last_error text,
  created_at timestamptz NOT NULL DEFAULT now(),
  done_at timestamptz
)
''',
  '''
CREATE INDEX phantom_merge_label_job_due
ON public.phantom_merge_label_job (next_attempt_at, created_at, merge_id)
WHERE state = 'queued'
''',
]);
