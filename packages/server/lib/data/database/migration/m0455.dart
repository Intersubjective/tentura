part of '_migrations.dart';

// The index supplies candidates, never permission. Only the author may match
// an unpublished revision. Keep keys when the subject changes their decision.
const _indexCurrentStatements = '''
INSERT INTO public.statement_lexical (statement_id, revision_id, keys)
SELECT s.id, r.id, public.field_content_keys(r.body)
FROM public.attributed_statement s
JOIN public.statement_revision r ON r.statement_id = s.id AND r.id = s.current_revision_id
WHERE s.withdrawn_at IS NULL AND s.subject_id IS NOT NULL
''';

final m0455 = Migration('0455', [
  // Quotes need a stable, opaque key. Do not expose a linked phantom's ID,
  // and do not reuse revisions if a note is deleted and created again.
  '''
ALTER TABLE public.person_note
  ADD COLUMN search_id text NOT NULL DEFAULT ('note:' || gen_random_uuid()) UNIQUE
''',
  '''
ALTER TABLE public.statement_lexical
  DROP CONSTRAINT statement_lexical_statement_id_revision_id_fkey,
  ADD FOREIGN KEY (statement_id, revision_id)
    REFERENCES public.statement_revision (statement_id, id) ON DELETE CASCADE
''',
  'DROP TRIGGER refresh_statement_approval ON public.statement_decision',
  // The deferred pointer can precede its revision, including on edit. Drop
  // stale keys on pointer changes and refresh when the revision arrives.
  '''
CREATE OR REPLACE FUNCTION public.refresh_statement_lexical() RETURNS trigger
LANGUAGE plpgsql AS \$\$
DECLARE
  target text;
BEGIN
  IF TG_TABLE_NAME = 'statement_revision' THEN
    target := NEW.statement_id;
  ELSE
    target := NEW.id;
  END IF;
  DELETE FROM public.statement_lexical WHERE statement_id = target;
  $_indexCurrentStatements AND s.id = target;
  RETURN NULL;
END
\$\$
''',
  '''
CREATE TRIGGER refresh_statement_insert AFTER INSERT ON public.statement_revision
FOR EACH ROW EXECUTE FUNCTION public.refresh_statement_lexical()
''',
  '''
CREATE OR REPLACE TRIGGER refresh_statement_revision
AFTER UPDATE OF current_revision_id, withdrawn_at, subject_id ON public.attributed_statement
FOR EACH ROW EXECUTE FUNCTION public.refresh_statement_lexical()
''',
  '$_indexCurrentStatements ON CONFLICT DO NOTHING',
]);
