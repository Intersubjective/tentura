part of '_migrations.dart';

/// Additional passages live and die with the original vector. Keep serving it
/// during the backfill, including if a replacement fails or loses its lease.
final m0445 = Migration('0445', [
  '''
ALTER TABLE public.search_index_vector
  ADD COLUMN passage_vectors bytea[],
  ADD COLUMN passage_means double precision[]
''',
  r'''
CREATE FUNCTION public.finish_search_index_passages(
  p_run integer, p_encoder text, p_background text, p_type text, p_id text,
  p_revision text, p_dimension integer, p_digest bytea, p_vector bytea,
  p_mean double precision, passages bytea[], means double precision[]
) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
  -- m0424 completes a job by INSERT. Remove a previous embedding only
  -- inside this transaction and roll back the removal on any refusal.
  PERFORM public.lock_search_index_source(p_type, p_id);
  DELETE FROM public.search_index_vector
  WHERE source_type = p_type AND source_id = p_id AND source_revision = p_revision
    AND encoder_version = p_encoder AND background_version = p_background;
  IF NOT public.finish_search_index_job(p_run, p_encoder, p_background, p_type,
      p_id, p_revision, p_dimension, 'float32le', p_digest, p_vector, p_mean) THEN
    RAISE no_data_found;
  END IF;
  IF cardinality(passages) > 0 THEN
    IF p_type <> 'statement' OR EXISTS (
      SELECT FROM unnest(passages, means) AS p(v, m)
      WHERE public.search_index_embedding_valid(
        'statement', p_dimension, 'float32le', sha256(v), v, m) IS NOT TRUE
    ) THEN
      RAISE check_violation;
    END IF;
    UPDATE public.search_index_vector SET passage_vectors = passages, passage_means = means
    WHERE source_type = p_type AND source_id = p_id AND source_revision = p_revision
      AND encoder_version = p_encoder AND background_version = p_background;
  END IF;
  RETURN true;
EXCEPTION WHEN no_data_found OR check_violation THEN
  RETURN false;
END
$$
''',
  '''
REVOKE ALL ON FUNCTION public.finish_search_index_passages(
  integer, text, text, text, text, text, integer, bytea, bytea,
  double precision, bytea[], double precision[]) FROM PUBLIC
''',
  // Old rows stay searchable. Jobs already pending (including quarantined
  // ones) keep their retry state. Only statements can have extra passages.
  r'''
INSERT INTO public.search_index_job
  (source_type, source_id, encoder_version, background_version, source_revision)
SELECT v.source_type, v.source_id, v.encoder_version, v.background_version, v.source_revision
FROM public.search_index_vector v
JOIN public.search_index_generation g USING (encoder_version, background_version)
JOIN public.statement_revision r ON r.id = v.source_revision AND r.statement_id = v.source_id
WHERE v.source_type = 'statement' AND g.state <> 'retained'
  AND (r.body ~ '[\r\n]' OR length(r.body) > 320)
ON CONFLICT DO NOTHING
''',
]);
