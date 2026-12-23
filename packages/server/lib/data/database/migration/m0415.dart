part of '_migrations.dart';

// Use the same language-prefixed, size-bounded keys as Field (m0409).
// Eligibility here is independent of the viewer. Discovery still rechecks
// the current decision, revision and visibility before computing any counts.
const _indexApprovedStatements = '''
INSERT INTO public.statement_lexical (statement_id, revision_id, keys)
SELECT s.id, r.id, public.field_content_keys(r.body)
FROM public.attributed_statement s
JOIN public.statement_revision r ON r.id = s.current_revision_id AND r.statement_id = s.id
JOIN public.statement_decision d ON d.statement_id = s.id AND d.revision_id = r.id
WHERE s.withdrawn_at IS NULL AND s.subject_id IS NOT NULL
  AND d.decision = 'approved' AND d.removed_at IS NULL
''';

final m0415 = Migration('0415', [
  '''
CREATE TABLE public.statement_lexical (
  statement_id text NOT NULL,
  revision_id text NOT NULL,
  keys text[] NOT NULL,
  PRIMARY KEY (statement_id, revision_id),
  FOREIGN KEY (statement_id, revision_id)
    REFERENCES public.statement_decision (statement_id, revision_id) ON DELETE CASCADE
)
''',
  'REVOKE ALL ON public.statement_lexical FROM PUBLIC',
  // Authoring and review serialize on the statement. A new revision cannot
  // inherit the previous approval, even when both changes commit together.
  '''
CREATE FUNCTION public.refresh_statement_lexical() RETURNS trigger
LANGUAGE plpgsql AS \$\$
DECLARE
  target text;
BEGIN
  IF TG_TABLE_NAME = 'statement_decision' THEN
    target := NEW.statement_id;
  ELSE
    target := NEW.id;
  END IF;
  DELETE FROM public.statement_lexical WHERE statement_id = target;
  $_indexApprovedStatements AND s.id = target;
  RETURN NULL;
END
\$\$
''',
  '''
CREATE TRIGGER refresh_statement_approval AFTER INSERT OR UPDATE ON public.statement_decision
FOR EACH ROW EXECUTE FUNCTION public.refresh_statement_lexical()
''',
  '''
CREATE TRIGGER refresh_statement_revision AFTER UPDATE OF current_revision_id, withdrawn_at
ON public.attributed_statement FOR EACH ROW EXECUTE FUNCTION public.refresh_statement_lexical()
''',
  _indexApprovedStatements,
  // Sparse approvals: update the index directly rather than leaving a pending
  // list to scan on each read.
  'CREATE INDEX statement_lexical_keys ON public.statement_lexical USING gin (keys) WITH (fastupdate = off)',
  // The matcher aggregates all offsets into one result per document. The
  // default estimate of 1,000 rows per call triggers JIT even for rare keys.
  'ALTER FUNCTION public.statement_search_match(text, text) ROWS 1',
]);
