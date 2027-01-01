part of '_migrations.dart';

/// Publication and authoring are independent heads. Backfill only live
/// approvals of the current text: never resurrect a historical approval.
final m0457 = Migration('0457', [
  '''
ALTER TABLE public.attributed_statement
  ADD COLUMN published_revision_id text,
  ADD CHECK (NOT starts_with(id, 'published:')),
  ADD FOREIGN KEY (id, published_revision_id)
    REFERENCES public.statement_decision (statement_id, revision_id)
    DEFERRABLE INITIALLY DEFERRED
''',
  '''
UPDATE public.attributed_statement s SET published_revision_id = d.revision_id
FROM public.statement_decision d
WHERE d.statement_id = s.id AND d.revision_id = s.current_revision_id
  AND d.decision = 'approved' AND d.removed_at IS NULL AND s.withdrawn_at IS NULL
''',
  // Approval and removal already run under the statement lock. Removing
  // the latest approval clears publication, never falls back to another one.
  r'''
CREATE OR REPLACE FUNCTION public.notify_statement_approval_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  UPDATE public.attributed_statement SET published_revision_id =
    CASE WHEN NEW.removed_at IS NULL THEN NEW.revision_id END
  WHERE id = NEW.statement_id AND withdrawn_at IS NULL AND
    ((NEW.removed_at IS NULL AND current_revision_id = NEW.revision_id) OR
     (NEW.removed_at IS NOT NULL AND published_revision_id = NEW.revision_id));
  IF FOUND THEN
    PERFORM public.notify_published_statements_change(s.subject_id, s.author_id)
    FROM public.attributed_statement s WHERE s.id = NEW.statement_id;
  END IF;
  RETURN NULL;
END
$$
''',
  r'''
CREATE OR REPLACE FUNCTION public.notify_statement_retraction() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.withdrawn_at IS NULL AND NEW.withdrawn_at IS NOT NULL
      AND OLD.published_revision_id IS NOT NULL THEN
    PERFORM public.notify_published_statements_change(OLD.subject_id, OLD.author_id);
  END IF;
  RETURN NULL;
END
$$
''',
  r'''
CREATE OR REPLACE FUNCTION public.refresh_statement_lexical() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  target text;
BEGIN
  IF TG_TABLE_NAME = 'statement_revision' THEN
    target := NEW.statement_id;
  ELSE
    target := NEW.id;
  END IF;
  DELETE FROM public.statement_lexical WHERE statement_id = target;
  INSERT INTO public.statement_lexical (statement_id, revision_id, keys)
  SELECT s.id, r.id, public.field_content_keys(r.body)
  FROM public.attributed_statement s
  JOIN public.statement_revision r ON r.statement_id = s.id
    AND r.id IN (s.current_revision_id, s.published_revision_id)
  WHERE s.id = target AND s.withdrawn_at IS NULL AND s.subject_id IS NOT NULL;
  RETURN NULL;
END
$$
''',
  '''
CREATE OR REPLACE TRIGGER refresh_statement_revision
AFTER UPDATE OF current_revision_id, published_revision_id, withdrawn_at, subject_id
ON public.attributed_statement FOR EACH ROW EXECUTE FUNCTION public.refresh_statement_lexical()
''',
  // The encoder has one slot per source and generation. Give the public
  // revision a second slot only while the two heads differ. Both slots
  // serialize on the same row and are joined by exact revision after auth.
  r'''
CREATE OR REPLACE FUNCTION public.search_index_sources()
RETURNS TABLE (source_type text, source_id text, source_revision text)
LANGUAGE sql STABLE AS $$
SELECT 'statement'::text, s.id, s.current_revision_id
FROM public.attributed_statement s
WHERE s.withdrawn_at IS NULL AND s.subject_id IS NOT NULL
UNION ALL
SELECT 'statement', 'published:' || s.id, s.published_revision_id
FROM public.attributed_statement s
WHERE s.withdrawn_at IS NULL AND s.subject_id IS NOT NULL
  AND s.published_revision_id <> s.current_revision_id
UNION ALL
SELECT 'statement', n.search_id, n.search_id || ':' || n.revision
FROM public.person_note n WHERE n.body ~ '[^[:space:]]'
UNION ALL
SELECT public.search_index_content_type(b.kind), b.id, b.field_content_revision::text
FROM public.beacon b WHERE public.field_content_eligible(b)
$$
''',
  r'''
CREATE OR REPLACE FUNCTION public.lock_search_index_source(p_type text, p_id text) RETURNS text
LANGUAGE plpgsql AS $$
BEGIN
  IF p_type = 'statement' AND starts_with(p_id, 'note:') THEN
    PERFORM 1 FROM public.person_note WHERE search_id = p_id FOR NO KEY UPDATE;
  ELSIF p_type = 'statement' THEN
    PERFORM 1 FROM public.attributed_statement
    WHERE id = regexp_replace(p_id, '^published:', '') FOR NO KEY UPDATE;
  ELSE
    PERFORM 1 FROM public.beacon WHERE id = p_id FOR NO KEY UPDATE;
  END IF;
  LOCK TABLE public.search_index_generation IN ROW SHARE MODE;
  RETURN (SELECT s.source_revision FROM public.search_index_sources() s
          WHERE s.source_type = p_type AND s.source_id = p_id);
END
$$
''',
  r'''
CREATE OR REPLACE FUNCTION public.search_index_passage(p_type text, p_id text, p_revision text)
RETURNS text LANGUAGE sql STABLE AS $$
SELECT left(CASE WHEN p_type = 'statement' AND starts_with(p_id, 'note:') THEN (
  SELECT n.body FROM public.person_note n
  WHERE n.search_id = p_id AND n.search_id || ':' || n.revision = p_revision
) WHEN p_type = 'statement' THEN (
  SELECT r.body FROM public.statement_revision r
  WHERE r.id = p_revision AND r.statement_id = regexp_replace(p_id, '^published:', '')
) ELSE (
  SELECT concat_ws(' ', nullif(b.title, ''), CASE WHEN b.kind = 0 THEN b.description ELSE m.body END)
  FROM public.beacon b
  LEFT JOIN public.beacon_room_message m
    ON m.id = b.post_root_message_id AND m.beacon_id = b.id AND m.thread_item_id IS NULL
  WHERE b.id = p_id AND b.field_content_revision::text = p_revision
) END, 4096)
$$
''',
  r'''
CREATE FUNCTION public.refresh_statement_search_index() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  target text := COALESCE(NEW.id, OLD.id);
BEGIN
  -- Move completed vectors before refresh purges the previous revision.
  -- Do not move leases: the original worker must fail its revision check.
  IF OLD.current_revision_id = NEW.published_revision_id
      AND NEW.published_revision_id <> NEW.current_revision_id THEN
    LOCK TABLE public.search_index_generation IN ROW SHARE MODE;
    UPDATE public.search_index_vector SET source_id = 'published:' || target
    WHERE source_type = 'statement' AND source_id = target
      AND source_revision = NEW.published_revision_id;
  END IF;
  PERFORM public.refresh_search_index_source('statement', target);
  IF OLD.published_revision_id <> OLD.current_revision_id
      OR NEW.published_revision_id <> NEW.current_revision_id THEN
    PERFORM public.refresh_search_index_source('statement', 'published:' || target);
  END IF;
  RETURN NULL;
END
$$
''',
  '''
CREATE OR REPLACE TRIGGER refresh_search_index
AFTER INSERT OR DELETE OR UPDATE OF current_revision_id, published_revision_id, withdrawn_at, subject_id
ON public.attributed_statement FOR EACH ROW EXECUTE FUNCTION public.refresh_statement_search_index()
''',
]);
