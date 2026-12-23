part of '_migrations.dart';

/// Statement authoring. A submission about a reference that is not an account
/// is stored like any other, but outside the account foreign key: no reader
/// can reach it, and it never becomes a statement about somebody.
final m0413 = Migration('0413', [
  '''
ALTER TABLE public.attributed_statement
  ALTER COLUMN subject_id DROP NOT NULL,
  ADD COLUMN unavailable_subject_id text,
  ADD CHECK (num_nonnulls(subject_id, unavailable_subject_id) = 1)
''',
  '''
ALTER TABLE public.statement_reservation
  ALTER COLUMN subject_id DROP NOT NULL,
  ADD COLUMN unavailable_subject_id text,
  ADD CHECK (num_nonnulls(subject_id, unavailable_subject_id) = 1)
''',
  // Written in the transaction of the change, once per revision and kind.
  '''
CREATE TABLE public.statement_change (
  statement_id text NOT NULL,
  revision_id text NOT NULL,
  kind text NOT NULL CHECK (kind IN ('submitted', 'published', 'edited', 'withdrawn')),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (statement_id, revision_id, kind),
  FOREIGN KEY (statement_id, revision_id)
    REFERENCES public.statement_revision (statement_id, id) ON DELETE CASCADE
)
''',
  'REVOKE ALL ON public.statement_change FROM PUBLIC',
]);
