part of '_migrations.dart';

/// Skip relationship fan-out for trust-edge updates that clients cannot see.
final m0411 = Migration('0411', [
  r'''
CREATE OR REPLACE FUNCTION public.notify_relationship_change() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
  changed_subject_ids text[];
  subject_chunk text[];
  user_ids text[];
  subject_index integer := 1;
  subject_count integer;
BEGIN
  -- Bulk trust maintenance (full recompute / single-source resync) rewrites
  -- prev_sent_weight for decay bookkeeping without changing any client-visible
  -- relationship. Those paths set this transaction-local flag so the rewrite
  -- does not fan a relationship invalidation out to every recipient.
  IF current_setting('tentura.suppress_relationship_notify', true) = '1' THEN
    RETURN NULL;
  END IF;
  IF TG_OP = 'INSERT' THEN
    SELECT array_agg(DISTINCT id ORDER BY id)
    INTO changed_subject_ids
    FROM (
      SELECT subject AS id FROM new_rows
      UNION
      SELECT object AS id FROM new_rows
    ) changed;
  ELSIF TG_OP = 'DELETE' THEN
    SELECT array_agg(DISTINCT id ORDER BY id)
    INTO changed_subject_ids
    FROM (
      SELECT subject AS id FROM old_rows
      UNION
      SELECT object AS id FROM old_rows
    ) changed;
  ELSIF TG_RELID = 'public.user_trust_edge'::regclass THEN
    -- Keep both endpoints of changed edges, including either key if an edge
    -- is re-keyed. Decay and unpublished same-sign changes are not visible.
    SELECT array_agg(DISTINCT endpoint.id ORDER BY endpoint.id)
    INTO changed_subject_ids
    FROM new_rows n FULL JOIN old_rows o USING (subject, object)
    CROSS JOIN LATERAL (VALUES (subject), (object)) AS endpoint(id)
    WHERE n.subject IS NULL OR o.subject IS NULL
       OR n.prev_sent_weight IS DISTINCT FROM o.prev_sent_weight
       OR sign(n.target_w) IS DISTINCT FROM sign(o.target_w);
  ELSE
    SELECT array_agg(DISTINCT id ORDER BY id)
    INTO changed_subject_ids
    FROM (
      SELECT subject AS id FROM new_rows
      UNION
      SELECT object AS id FROM new_rows
      UNION
      SELECT subject AS id FROM old_rows
      UNION
      SELECT object AS id FROM old_rows
    ) changed;
  END IF;

  subject_count := cardinality(COALESCE(changed_subject_ids, ARRAY[]::text[]));
  WHILE subject_index <= subject_count LOOP
    subject_chunk := changed_subject_ids[
      subject_index:LEAST(subject_index + 99, subject_count)
    ];
    user_ids := public.realtime_subject_recipients(subject_chunk);
    PERFORM public.emit_realtime_entity_change(
      'relationship',
      subject_chunk[1],
      lower(TG_OP),
      user_ids
    );
    subject_index := subject_index + cardinality(subject_chunk);
  END LOOP;
  RETURN NULL;
EXCEPTION
  WHEN OTHERS THEN
    RAISE WARNING 'notify_relationship_change failed without aborting write: %', SQLERRM;
    RETURN NULL;
END;
$$
''',
]);
