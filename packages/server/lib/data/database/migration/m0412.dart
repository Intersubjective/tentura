part of '_migrations.dart';

// A reservation survives withdrawal, decisions and visibility changes. It is
// keyed like a revision so a replay cannot consume another slot.
final m0412 = Migration('0412', [
  '''
CREATE TABLE public.statement_reservation (
  author_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  submission_key text NOT NULL CHECK (btrim(submission_key) <> ''),
  subject_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (author_id, submission_key)
)
''',
  'CREATE INDEX statement_reservation_window ON public.statement_reservation (author_id, created_at)',
  'REVOKE ALL ON public.statement_reservation FROM PUBLIC',
]);
