part of '_migrations.dart';

/// The source row serializes publication, edits, expiry and backfill. Missing
/// documents are the durable work list; upgrading need not rewrite beacons.
final m0409 = Migration('0409', [
  '''
ALTER TABLE public.beacon ADD COLUMN field_content_revision bigint NOT NULL DEFAULT 1
''',
  '''
CREATE TABLE public.field_content_lexical (
  beacon_id text PRIMARY KEY REFERENCES public.beacon(id) ON DELETE CASCADE,
  source_revision bigint NOT NULL,
  keys text[] NOT NULL
)
''',
  'REVOKE ALL ON public.field_content_lexical FROM PUBLIC',
  'CREATE INDEX field_content_keys ON public.field_content_lexical USING gin (keys)',
  r'''
CREATE FUNCTION public.field_content_keys(body text) RETURNS text[]
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
-- Keep dictionaries separate and exact terms intact, including punctuation.
-- A long unbroken word must not exceed the GIN key size and abort publication.
SELECT ARRAY(
  SELECT CASE WHEN octet_length(key) > 2000
    THEN '#' || encode(sha256(convert_to(key, 'UTF8')), 'hex') ELSE key END
  FROM public.statement_search_tokens(body) t
  CROSS JOIN LATERAL unnest(ARRAY['=' || term, 'nl:' || dutch,
    'en:' || english, 'ru:' || russian]) AS k(key)
  WHERE key IS NOT NULL
  ORDER BY t.start_utf16
)
$$
''',
  r'''
CREATE FUNCTION public.field_content_eligible(b public.beacon) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT AS $$
SELECT b.published_at IS NOT NULL AND b.user_id IS NOT NULL AND (
  (b.kind = 0 AND b.status IN (0, 4, 5, 6, 7, 8)) OR
  (b.kind = 1 AND b.status IN (0, 6) AND b.post_root_message_id IS NOT NULL)
)
$$
''',
  r'''
CREATE FUNCTION public.index_field_content(b public.beacon) RETURNS void
LANGUAGE sql AS $$
INSERT INTO public.field_content_lexical AS stored (beacon_id, source_revision, keys)
SELECT b.id, b.field_content_revision, public.field_content_keys(concat_ws(' ', b.title,
  CASE WHEN b.kind = 0 THEN b.description ELSE (
    SELECT m.body FROM public.beacon_room_message m
    WHERE m.id = b.post_root_message_id AND m.beacon_id = b.id AND m.thread_item_id IS NULL
  ) END))
ON CONFLICT (beacon_id) DO UPDATE
SET source_revision = excluded.source_revision, keys = excluded.keys
WHERE stored.source_revision < excluded.source_revision
$$
''',
  r'''
CREATE FUNCTION public.bump_field_content_revision() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  NEW.field_content_revision := OLD.field_content_revision + 1;
  RETURN NEW;
END
$$
''',
  '''
CREATE TRIGGER bump_field_content_revision BEFORE UPDATE ON public.beacon
FOR EACH ROW WHEN (
  (OLD.title, OLD.description, OLD.post_root_message_id, OLD.published_at, OLD.status, OLD.user_id)
  IS DISTINCT FROM
  (NEW.title, NEW.description, NEW.post_root_message_id, NEW.published_at, NEW.status, NEW.user_id)
) EXECUTE FUNCTION public.bump_field_content_revision()
''',
  r'''
CREATE FUNCTION public.refresh_field_content() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' OR OLD.field_content_revision <> NEW.field_content_revision THEN
    IF public.field_content_eligible(NEW) THEN
      PERFORM public.index_field_content(NEW);
    ELSE
      DELETE FROM public.field_content_lexical WHERE beacon_id = NEW.id;
    END IF;
  END IF;
  RETURN NULL;
END
$$
''',
  '''
CREATE TRIGGER refresh_field_content AFTER INSERT OR UPDATE ON public.beacon
FOR EACH ROW EXECUTE FUNCTION public.refresh_field_content()
''',
  r'''
CREATE FUNCTION public.field_post_root_edited() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  UPDATE public.beacon SET field_content_revision = field_content_revision + 1
  WHERE id = NEW.beacon_id AND kind = 1 AND post_root_message_id = NEW.id;
  RETURN NULL;
END
$$
''',
  '''
CREATE TRIGGER field_post_root_edited AFTER UPDATE OF body ON public.beacon_room_message
FOR EACH ROW WHEN (OLD.body IS DISTINCT FROM NEW.body)
EXECUTE FUNCTION public.field_post_root_edited()
''',
  r'''
CREATE FUNCTION public.backfill_field_content(batch_size integer) RETURNS integer
LANGUAGE plpgsql AS $$
DECLARE
  item public.beacon;
  processed integer := 0;
BEGIN
  IF batch_size IS NULL OR batch_size < 1 THEN
    RAISE EXCEPTION 'Positive batch size required' USING ERRCODE = '22023';
  END IF;
  -- Wait for pending writers: zero must mean drained, not just locked.
  FOR item IN
    SELECT b.* FROM public.beacon b
    WHERE public.field_content_eligible(b) AND NOT EXISTS (
      SELECT FROM public.field_content_lexical l
      WHERE l.beacon_id = b.id AND l.source_revision = b.field_content_revision
    )
    ORDER BY b.id LIMIT batch_size FOR NO KEY UPDATE OF b
  LOOP
    PERFORM public.index_field_content(item);
    processed := processed + 1;
  END LOOP;
  RETURN processed;
END
$$
''',
  'REVOKE ALL ON FUNCTION public.backfill_field_content(integer) FROM PUBLIC',
]);
