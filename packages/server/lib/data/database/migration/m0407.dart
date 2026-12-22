part of '_migrations.dart';

/// Server-only statements. The current pointer and first revision are created
/// together; the deferred FK makes a committed identity without a revision
/// impossible. No existing labels are imported.
final m0407 = Migration('0407', [
  '''
CREATE TABLE public.attributed_statement (
  id text PRIMARY KEY,
  author_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  subject_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  current_revision_id text NOT NULL,
  withdrawn_at timestamptz,
  UNIQUE (id, author_id)
)
''',
  'CREATE INDEX statement_author_idx ON public.attributed_statement (author_id)',
  'CREATE INDEX statement_subject_idx ON public.attributed_statement (subject_id)',
  '''
CREATE TABLE public.statement_revision (
  id text PRIMARY KEY,
  statement_id text NOT NULL,
  author_id text NOT NULL,
  submission_key text NOT NULL CHECK (btrim(submission_key) <> ''),
  revision_number integer NOT NULL CHECK (revision_number > 0),
  body text NOT NULL CHECK (body ~ '[^[:space:]]'),
  request_id text REFERENCES public.beacon(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (statement_id, author_id)
    REFERENCES public.attributed_statement (id, author_id) ON DELETE CASCADE,
  UNIQUE (statement_id, id),
  UNIQUE (statement_id, revision_number),
  UNIQUE (author_id, submission_key)
)
''',
  '''
CREATE INDEX statement_request_idx ON public.statement_revision (request_id)
WHERE request_id IS NOT NULL
''',
  '''
ALTER TABLE public.attributed_statement
  ADD FOREIGN KEY (id, current_revision_id)
  REFERENCES public.statement_revision (statement_id, id)
  DEFERRABLE INITIALLY DEFERRED
''',
  r'''
CREATE FUNCTION public.guard_statement_revision() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  -- A Request deletion can clear its link, but cannot rewrite the revision.
  IF OLD.request_id IS NOT NULL AND NEW.request_id IS NULL
     AND (to_jsonb(NEW) - 'request_id') = (to_jsonb(OLD) - 'request_id') THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'Statement revisions are immutable';
END
$$
''',
  '''
CREATE TRIGGER statement_revision_immutable BEFORE UPDATE ON public.statement_revision
FOR EACH ROW EXECUTE FUNCTION public.guard_statement_revision()
''',
  '''
CREATE TABLE public.statement_decision (
  statement_id text NOT NULL,
  revision_id text NOT NULL,
  decision text NOT NULL CHECK (decision IN ('approved', 'declined')),
  decided_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (statement_id, revision_id),
  FOREIGN KEY (statement_id, revision_id)
    REFERENCES public.statement_revision (statement_id, id) ON DELETE CASCADE
)
''',
  '''
CREATE TABLE public.statement_response (
  statement_id text NOT NULL,
  revision_id text NOT NULL,
  body text NOT NULL CHECK (body ~ '[^[:space:]]'),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (statement_id, revision_id),
  FOREIGN KEY (statement_id, revision_id)
    REFERENCES public.statement_decision (statement_id, revision_id) ON DELETE CASCADE
)
''',
  // Deliberately no FK to the source: moderation evidence has its own expiry
  // and must survive deletion without retaining any account identifiers.
  '''
CREATE TABLE public.statement_report_copy (
  id text PRIMARY KEY,
  revision_id text NOT NULL,
  kind text NOT NULL CHECK (kind IN ('statement', 'response')),
  body text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (revision_id, kind)
)
''',
  'CREATE INDEX statement_response_age_idx ON public.statement_response (created_at)',
  'CREATE INDEX statement_report_age_idx ON public.statement_report_copy (created_at)',
  '''
REVOKE ALL ON public.attributed_statement, public.statement_revision,
  public.statement_decision, public.statement_response, public.statement_report_copy
FROM PUBLIC
''',
]);
