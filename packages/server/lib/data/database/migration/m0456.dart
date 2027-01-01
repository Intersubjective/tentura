part of '_migrations.dart';

/// Private passages use the statement encoder (including its background mean
/// and passage splitting). The note namespace is disjoint from statement IDs.
/// Jobs and vectors carry opaque keys, never text or identities. As in m0424,
/// the worker backfills existing revisions in bounded batches; authorization
/// happens before joining the active vectors, not when scheduling work.
final m0456 = Migration('0456', [
  '''
ALTER TABLE public.attributed_statement ADD CHECK (NOT starts_with(id, 'note:'))
''',
  '''
ALTER TABLE public.person_note ADD CHECK (starts_with(search_id, 'note:'))
''',
  r'''
CREATE OR REPLACE FUNCTION public.search_index_sources()
RETURNS TABLE (source_type text, source_id text, source_revision text)
LANGUAGE sql STABLE AS $$
SELECT 'statement'::text, s.id, s.current_revision_id
FROM public.attributed_statement s
WHERE s.withdrawn_at IS NULL AND s.subject_id IS NOT NULL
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
    PERFORM 1 FROM public.attributed_statement WHERE id = p_id FOR NO KEY UPDATE;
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
  WHERE r.id = p_revision AND r.statement_id = p_id
) ELSE (
  SELECT concat_ws(' ', nullif(b.title, ''), CASE WHEN b.kind = 0 THEN b.description ELSE m.body END)
  FROM public.beacon b
  LEFT JOIN public.beacon_room_message m
    ON m.id = b.post_root_message_id AND m.beacon_id = b.id AND m.thread_item_id IS NULL
  WHERE b.id = p_id AND b.field_content_revision::text = p_revision
) END, 4096)
$$
''',
  'DROP TRIGGER refresh_search_index ON public.statement_decision',
  '''
CREATE OR REPLACE TRIGGER refresh_search_index
AFTER INSERT OR DELETE OR UPDATE OF current_revision_id, withdrawn_at, subject_id
ON public.attributed_statement FOR EACH ROW EXECUTE FUNCTION public.refresh_search_index()
''',
  r'''
CREATE FUNCTION public.refresh_note_search_index() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  PERFORM public.refresh_search_index_source('statement',
    CASE WHEN TG_OP = 'DELETE' THEN OLD.search_id ELSE NEW.search_id END);
  RETURN NULL;
END
$$
''',
  '''
CREATE TRIGGER refresh_search_index AFTER INSERT OR UPDATE OR DELETE ON public.person_note
FOR EACH ROW EXECUTE FUNCTION public.refresh_note_search_index()
''',
]);
