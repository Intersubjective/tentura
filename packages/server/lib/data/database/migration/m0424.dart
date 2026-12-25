part of '_migrations.dart';

/// Durable work and vectors for semantic search. Each source has at most one
/// row per generation, always for its current revision: edits and removals
/// purge every generation in their own transaction.
///
/// Lock order is the source row, then the generation table. Source changes
/// share the generation table; staging and switching take it exclusively, so
/// neither can miss a change that has not committed yet. Readers never wait.
final m0424 = Migration('0424', [
  // Deferrable: a switch exchanges two states in one statement.
  '''
CREATE TABLE public.search_index_generation (
  encoder_version text NOT NULL CHECK (encoder_version <> ''),
  background_version text NOT NULL CHECK (background_version <> ''),
  state text NOT NULL CHECK (state IN ('active', 'staged', 'retained')),
  PRIMARY KEY (encoder_version, background_version),
  UNIQUE (state) DEFERRABLE INITIALLY IMMEDIATE
)
''',
  '''
CREATE TABLE public.search_index_job (
  source_type text NOT NULL CHECK (source_type IN ('statement', 'request', 'post')),
  source_id text NOT NULL,
  encoder_version text NOT NULL,
  background_version text NOT NULL,
  source_revision text NOT NULL,
  PRIMARY KEY (source_type, source_id, encoder_version, background_version),
  FOREIGN KEY (encoder_version, background_version)
    REFERENCES public.search_index_generation ON DELETE CASCADE
)
''',
  // PostgreSQL cannot cast bytea to float4, so read the IEEE 754 fields. An
  // exponent of 255 is NaN or infinity; subnormals are too small to matter.
  r'''
CREATE FUNCTION public.search_index_embedding_valid(
  source_type text, dimension integer, format text, digest bytea, vector bytea,
  mean double precision
) RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
SELECT CASE WHEN dimension = 768 AND format = 'float32le'
  AND octet_length(vector) = dimension * 4 AND digest = sha256(vector)
  AND (source_type = 'statement') = (mean IS NOT NULL)
  AND (mean IS NULL OR (mean > '-Infinity' AND mean < 'Infinity'))
THEN (
  SELECT max(exponent) < 255 AND abs(sqrt(sum(
    ((8388608 + fraction) * power(2::double precision, exponent - 150)) ^ 2
  )) - 1) < 0.0001
  FROM generate_series(0, octet_length(vector) - 4, 4) AS i
  CROSS JOIN LATERAL (SELECT
    ((get_byte(vector, i + 3) & 127) << 1) | (get_byte(vector, i + 2) >> 7) AS exponent,
    ((get_byte(vector, i + 2) & 127) << 16) | (get_byte(vector, i + 1) << 8)
      | get_byte(vector, i) AS fraction
  ) AS value
) ELSE false END
$$
''',
  '''
CREATE TABLE public.search_index_vector (
  source_type text NOT NULL CHECK (source_type IN ('statement', 'request', 'post')),
  source_id text NOT NULL,
  encoder_version text NOT NULL,
  background_version text NOT NULL,
  source_revision text NOT NULL,
  dimension integer NOT NULL,
  format text NOT NULL,
  digest bytea NOT NULL,
  vector bytea NOT NULL,
  mean double precision,
  PRIMARY KEY (source_type, source_id, encoder_version, background_version),
  FOREIGN KEY (encoder_version, background_version)
    REFERENCES public.search_index_generation ON DELETE CASCADE,
  CONSTRAINT search_index_vector_valid CHECK (public.search_index_embedding_valid(
    source_type, dimension, format, digest, vector, mean))
)
''',
  '''
REVOKE ALL ON public.search_index_generation, public.search_index_job,
  public.search_index_vector FROM PUBLIC
''',
  r'''
CREATE FUNCTION public.search_index_content_type(kind smallint) RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
SELECT CASE kind WHEN 0 THEN 'request' ELSE 'post' END
$$
''',
  // The same eligibility as the lexical index (m0409, m0417). Not a view: that
  // would pin the columns of beacon.
  r'''
CREATE FUNCTION public.search_index_sources()
RETURNS TABLE (source_type text, source_id text, source_revision text)
LANGUAGE sql STABLE AS $$
SELECT 'statement'::text, s.id, s.current_revision_id
FROM public.attributed_statement s
JOIN public.statement_decision d
  ON d.statement_id = s.id AND d.revision_id = s.current_revision_id
WHERE s.withdrawn_at IS NULL AND s.subject_id IS NOT NULL
  AND d.decision = 'approved' AND d.removed_at IS NULL
UNION ALL
SELECT public.search_index_content_type(b.kind), b.id, b.field_content_revision::text
FROM public.beacon b WHERE public.field_content_eligible(b)
$$
''',
  // The eligible revision, or NULL. It cannot change until this transaction
  // ends. Each statement below sees what committed while the locks waited.
  r'''
CREATE FUNCTION public.lock_search_index_source(p_type text, p_id text) RETURNS text
LANGUAGE plpgsql AS $$
BEGIN
  IF p_type = 'statement' THEN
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
CREATE FUNCTION public.refresh_search_index_source(p_type text, p_id text) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  revision text := public.lock_search_index_source(p_type, p_id);
BEGIN
  DELETE FROM public.search_index_job
  WHERE source_type = p_type AND source_id = p_id
    AND source_revision IS DISTINCT FROM revision;
  DELETE FROM public.search_index_vector
  WHERE source_type = p_type AND source_id = p_id
    AND source_revision IS DISTINCT FROM revision;
  IF revision IS NOT NULL THEN
    INSERT INTO public.search_index_job
      (source_type, source_id, encoder_version, background_version, source_revision)
    SELECT p_type, p_id, g.encoder_version, g.background_version, revision
    FROM public.search_index_generation g
    WHERE g.state <> 'retained' AND NOT EXISTS (
      SELECT FROM public.search_index_vector v
      WHERE v.source_type = p_type AND v.source_id = p_id
        AND v.encoder_version = g.encoder_version
        AND v.background_version = g.background_version
    )
    ON CONFLICT DO NOTHING;
  END IF;
END
$$
''',
  r'''
CREATE FUNCTION public.refresh_search_index() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  changed record;
BEGIN
  IF TG_OP = 'DELETE' THEN changed := OLD; ELSE changed := NEW; END IF;
  IF TG_TABLE_NAME = 'beacon' THEN
    PERFORM public.refresh_search_index_source(
      public.search_index_content_type(changed.kind), changed.id);
  ELSIF TG_TABLE_NAME = 'attributed_statement' THEN
    PERFORM public.refresh_search_index_source('statement', changed.id);
  ELSE
    PERFORM public.refresh_search_index_source('statement', changed.statement_id);
  END IF;
  RETURN NULL;
END
$$
''',
  '''
CREATE TRIGGER refresh_search_index AFTER INSERT OR UPDATE ON public.statement_decision
FOR EACH ROW EXECUTE FUNCTION public.refresh_search_index()
''',
  '''
CREATE TRIGGER refresh_search_index AFTER DELETE OR UPDATE OF current_revision_id, withdrawn_at
ON public.attributed_statement FOR EACH ROW EXECUTE FUNCTION public.refresh_search_index()
''',
  '''
CREATE TRIGGER refresh_search_index AFTER INSERT OR DELETE ON public.beacon
FOR EACH ROW EXECUTE FUNCTION public.refresh_search_index()
''',
  '''
CREATE TRIGGER refresh_search_index_revision AFTER UPDATE ON public.beacon
FOR EACH ROW WHEN (OLD.field_content_revision <> NEW.field_content_revision)
EXECUTE FUNCTION public.refresh_search_index()
''',
  // Queues nothing: backfill does that in bounded steps. The retained pair
  // keeps its vectors when a rollback stages it again.
  r'''
CREATE FUNCTION public.stage_search_index(p_encoder text, p_background text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  LOCK TABLE public.search_index_generation IN EXCLUSIVE MODE;
  DELETE FROM public.search_index_generation
  WHERE state = 'staged'
    AND (encoder_version, background_version) <> (p_encoder, p_background);
  INSERT INTO public.search_index_generation AS g (encoder_version, background_version, state)
  VALUES (p_encoder, p_background, 'staged')
  ON CONFLICT (encoder_version, background_version)
  DO UPDATE SET state = 'staged' WHERE g.state = 'retained';
END
$$
''',
  // Also the reconciliation after indexing was off. Zero means drained.
  r'''
CREATE FUNCTION public.backfill_search_index(batch_size integer) RETURNS integer
LANGUAGE plpgsql AS $$
DECLARE
  item record;
  processed integer := 0;
BEGIN
  IF batch_size IS NULL OR batch_size < 1 THEN
    RAISE EXCEPTION 'Positive batch size required' USING ERRCODE = '22023';
  END IF;
  FOR item IN
    SELECT s.source_type, s.source_id
    FROM public.search_index_sources() s CROSS JOIN public.search_index_generation g
    WHERE g.state <> 'retained' AND NOT EXISTS (
      SELECT FROM public.search_index_job j
      WHERE j.source_type = s.source_type AND j.source_id = s.source_id
        AND j.encoder_version = g.encoder_version
        AND j.background_version = g.background_version
        AND j.source_revision = s.source_revision
    ) AND NOT EXISTS (
      SELECT FROM public.search_index_vector v
      WHERE v.source_type = s.source_type AND v.source_id = s.source_id
        AND v.encoder_version = g.encoder_version
        AND v.background_version = g.background_version
        AND v.source_revision = s.source_revision
    )
    UNION
    SELECT stored.source_type, stored.source_id FROM (
      SELECT source_type, source_id, source_revision FROM public.search_index_job
      UNION ALL
      SELECT source_type, source_id, source_revision FROM public.search_index_vector
    ) stored
    WHERE stored.source_revision IS DISTINCT FROM (
      SELECT s.source_revision FROM public.search_index_sources() s
      WHERE s.source_type = stored.source_type AND s.source_id = stored.source_id
    )
    ORDER BY source_type, source_id LIMIT batch_size
  LOOP
    PERFORM public.refresh_search_index_source(item.source_type, item.source_id);
    processed := processed + 1;
  END LOOP;
  RETURN processed;
END
$$
''',
  r'''
CREATE FUNCTION public.complete_search_index_job(
  p_encoder text, p_background text, p_type text, p_id text, p_revision text,
  p_dimension integer, p_format text, p_digest bytea, p_vector bytea,
  p_mean double precision
) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
  IF public.lock_search_index_source(p_type, p_id) IS DISTINCT FROM p_revision THEN
    RETURN false;
  END IF;
  DELETE FROM public.search_index_job
  WHERE source_type = p_type AND source_id = p_id AND source_revision = p_revision
    AND encoder_version = p_encoder AND background_version = p_background;
  IF NOT FOUND THEN
    RETURN false;
  END IF;
  INSERT INTO public.search_index_vector
    (source_type, source_id, encoder_version, background_version, source_revision,
     dimension, format, digest, vector, mean)
  VALUES (p_type, p_id, p_encoder, p_background, p_revision,
          p_dimension, p_format, p_digest, p_vector, p_mean);
  RETURN true;
EXCEPTION WHEN check_violation OR not_null_violation THEN
  -- An invalid embedding: the job is back. The original error would quote the
  -- rejected vector to the client and the server log.
  RETURN false;
END
$$
''',
  r'''
CREATE FUNCTION public.activate_search_index(p_encoder text, p_background text) RETURNS boolean
LANGUAGE plpgsql AS $$
DECLARE
  current_state text;
BEGIN
  LOCK TABLE public.search_index_generation IN EXCLUSIVE MODE;
  SELECT state INTO current_state FROM public.search_index_generation
  WHERE encoder_version = p_encoder AND background_version = p_background;
  IF current_state = 'active' THEN
    RETURN true;
  END IF;
  IF current_state IS DISTINCT FROM 'staged' OR EXISTS (
    SELECT FROM public.search_index_sources() s WHERE NOT EXISTS (
      SELECT FROM public.search_index_vector v
      WHERE v.source_type = s.source_type AND v.source_id = s.source_id
        AND v.source_revision = s.source_revision
        AND v.encoder_version = p_encoder AND v.background_version = p_background
    )
  ) THEN
    RETURN false;
  END IF;
  DELETE FROM public.search_index_generation WHERE state = 'retained';
  UPDATE public.search_index_generation
  SET state = CASE state WHEN 'staged' THEN 'active' ELSE 'retained' END;
  -- The retained generation is only purged until it is staged again.
  DELETE FROM public.search_index_job
  WHERE (encoder_version, background_version) <> (p_encoder, p_background);
  RETURN true;
END
$$
''',
  r'''
CREATE FUNCTION public.current_search_index_vectors() RETURNS SETOF public.search_index_vector
LANGUAGE sql STABLE AS $$
SELECT v.* FROM public.search_index_vector v
JOIN public.search_index_generation g USING (encoder_version, background_version)
WHERE g.state = 'active'
$$
''',
  '''
REVOKE ALL ON FUNCTION public.stage_search_index(text, text),
  public.backfill_search_index(integer),
  public.complete_search_index_job(
    text, text, text, text, text, integer, text, bytea, bytea, double precision),
  public.activate_search_index(text, text),
  public.current_search_index_vectors() FROM PUBLIC
''',
]);
