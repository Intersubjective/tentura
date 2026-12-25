part of '_migrations.dart';

/// Leased consumption of the indexing jobs, and what has to outlive a server
/// whose native encoder ended the process.
///
/// A run is one server process with the encoder. Its session holds the
/// advisory lock (425, run ID) for as long as it lives, so a run whose lock is
/// free has died. native_since is committed before a native call begins and
/// cleared after the last one returned: a dead run that still has it crashed.
/// Nothing here may say what a query was.
///
/// Lock order is still the source row, the generation table, then the job.
final m0425 = Migration('0425', [
  // available_at is the earliest next attempt of a queued job and the end of
  // the lease of a leased or encoding one.
  '''
ALTER TABLE public.search_index_job
  ADD COLUMN state text NOT NULL DEFAULT 'queued'
    CHECK (state IN ('queued', 'leased', 'encoding', 'quarantined')),
  ADD COLUMN run_id integer,
  ADD COLUMN attempts integer NOT NULL DEFAULT 0,
  ADD COLUMN available_at timestamptz NOT NULL DEFAULT now(),
  ADD CONSTRAINT search_index_job_holder CHECK (
    (state IN ('leased', 'encoding')) = (run_id IS NOT NULL))
''',
  '''
CREATE TABLE public.semantic_encoder_run (
  id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  native_since timestamptz
)
''',
  '''
CREATE TABLE public.semantic_encoder_crash (
  id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  crashed_at timestamptz NOT NULL
)
''',
  // The encoder is not loaded while the row exists. Only the operator's
  // command deletes it.
  '''
CREATE TABLE public.semantic_safe_mode (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  since timestamptz NOT NULL DEFAULT now()
)
''',
  '''
REVOKE ALL ON public.semantic_encoder_run, public.semantic_encoder_crash,
  public.semantic_safe_mode FROM PUBLIC
''',
  r'''
CREATE FUNCTION public.recent_semantic_encoder_crashes(p_until timestamptz) RETURNS integer
LANGUAGE sql STABLE AS $$
SELECT count(*)::integer FROM public.semantic_encoder_crash
WHERE crashed_at > p_until - interval '10 minutes'
$$
''',
  // The session of a process that has just died may still exist, so a starting
  // server gives the lock of a run in a native call p_wait to become free. p_own
  // is the run that asks, whose own session may just be reconnecting.
  r'''
CREATE FUNCTION public.bury_semantic_encoder_runs(p_own integer, p_wait interval) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  run record;
  crashed timestamptz;
BEGIN
  FOR run IN SELECT id, native_since FROM public.semantic_encoder_run
    WHERE id IS DISTINCT FROM p_own ORDER BY id LOOP
    IF NOT pg_try_advisory_xact_lock(425, run.id) THEN
      CONTINUE WHEN run.native_since IS NULL OR p_wait <= interval '0';
      BEGIN
        PERFORM set_config(
          'lock_timeout', (extract(epoch FROM p_wait) * 1000)::integer::text, true);
        PERFORM pg_advisory_xact_lock(425, run.id);
      EXCEPTION WHEN lock_not_available THEN
        CONTINUE;
      END;
    END IF;
    DELETE FROM public.semantic_encoder_run WHERE id = run.id
    RETURNING native_since INTO crashed;
    CONTINUE WHEN crashed IS NULL;
    -- Its other lease, if any, simply expires.
    UPDATE public.search_index_job SET state = 'quarantined', run_id = NULL
    WHERE run_id = run.id AND state = 'encoding';
    DELETE FROM public.semantic_encoder_crash
    WHERE crashed_at <= crashed - interval '10 minutes';
    INSERT INTO public.semantic_encoder_crash (crashed_at) VALUES (crashed);
    IF public.recent_semantic_encoder_crashes(crashed) >= 2 THEN
      INSERT INTO public.semantic_safe_mode DEFAULT VALUES ON CONFLICT DO NOTHING;
    END IF;
  END LOOP;
END
$$
''',
  // The new run, already marked as in a native call: it loads the library
  // next. NULL in safe mode.
  r'''
CREATE FUNCTION public.start_semantic_encoder_run() RETURNS integer
LANGUAGE plpgsql AS $$
DECLARE
  started integer;
BEGIN
  PERFORM public.bury_semantic_encoder_runs(NULL, interval '1 second');
  IF EXISTS (SELECT FROM public.semantic_safe_mode) THEN
    RETURN NULL;
  END IF;
  INSERT INTO public.semantic_encoder_run (native_since) VALUES (now())
  RETURNING id INTO started;
  PERFORM pg_advisory_lock(425, started);
  RETURN started;
END
$$
''',
  r'''
CREATE FUNCTION public.end_semantic_encoder_run(p_run integer) RETURNS void
LANGUAGE sql AS $$
UPDATE public.search_index_job SET state = 'queued', run_id = NULL, available_at = now()
WHERE run_id = p_run;
DELETE FROM public.semantic_encoder_run WHERE id = p_run
$$
''',
  // The text the lexical index reads, of exactly this revision, and no longer
  // than the encoder accepts.
  r'''
CREATE FUNCTION public.search_index_passage(p_type text, p_id text, p_revision text)
RETURNS text LANGUAGE sql STABLE AS $$
SELECT left(CASE WHEN p_type = 'statement' THEN (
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
  r'''
CREATE FUNCTION public.claim_search_index_job(p_run integer, p_encoder text, p_background text)
RETURNS TABLE (source_type text, source_id text, source_revision text, passage text)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
BEGIN
  PERFORM public.bury_semantic_encoder_runs(p_run, interval '0');
  -- Materialized: a join could look for the due job again, and lease several.
  RETURN QUERY
  WITH due AS MATERIALIZED (
    SELECT source_type, source_id FROM public.search_index_job
    WHERE encoder_version = p_encoder AND background_version = p_background
      AND state <> 'quarantined' AND available_at <= now()
    ORDER BY available_at, source_type, source_id
    LIMIT 1 FOR UPDATE SKIP LOCKED
  )
  UPDATE public.search_index_job j
  SET state = 'leased', run_id = p_run, available_at = now() + interval '5 minutes'
  FROM due
  WHERE j.source_type = due.source_type AND j.source_id = due.source_id
    AND j.encoder_version = p_encoder AND j.background_version = p_background
  RETURNING j.source_type, j.source_id, j.source_revision,
    public.search_index_passage(j.source_type, j.source_id, j.source_revision);
END
$$
''',
  // False when the lease is lost: then nothing may be stored either.
  r'''
CREATE FUNCTION public.finish_search_index_job(
  p_run integer, p_encoder text, p_background text, p_type text, p_id text,
  p_revision text, p_dimension integer, p_format text, p_digest bytea,
  p_vector bytea, p_mean double precision
) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
  PERFORM public.lock_search_index_source(p_type, p_id);
  PERFORM 1 FROM public.search_index_job
  WHERE run_id = p_run AND source_type = p_type AND source_id = p_id
    AND source_revision = p_revision AND encoder_version = p_encoder
    AND background_version = p_background
  FOR UPDATE;
  RETURN FOUND AND public.complete_search_index_job(
    p_encoder, p_background, p_type, p_id, p_revision,
    p_dimension, p_format, p_digest, p_vector, p_mean);
END
$$
''',
  '''
REVOKE ALL ON FUNCTION public.recent_semantic_encoder_crashes(timestamptz),
  public.bury_semantic_encoder_runs(integer, interval),
  public.start_semantic_encoder_run(),
  public.end_semantic_encoder_run(integer),
  public.search_index_passage(text, text, text),
  public.claim_search_index_job(integer, text, text),
  public.finish_search_index_job(
    integer, text, text, text, text, text, integer, text, bytea, bytea, double precision)
  FROM PUBLIC
''',
]);
