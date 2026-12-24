part of '_migrations.dart';

/// Index shared media references and retain legacy Fact file keys when the
/// originating room attachment is subsequently removed. Short-lived upload
/// reservations let the collector avoid keys being reused without holding a
/// connection or transaction open across storage I/O.
final m0380 = Migration('0380', [
  '''
UPDATE public.beacon_fact_card_revision r
SET attachments_json = updated.attachments
FROM (
  SELECT revision.id,
         jsonb_agg(
           CASE WHEN a.file_url <> '' AND COALESCE(e.item->>'fileKey', '') = ''
                THEN e.item || jsonb_build_object('fileKey', a.file_url)
                ELSE e.item END ORDER BY e.position
         ) AS attachments
  FROM public.beacon_fact_card_revision revision
  JOIN public.beacon_fact_card f ON f.id = revision.fact_card_id
  CROSS JOIN LATERAL jsonb_array_elements(
    CASE WHEN jsonb_typeof(revision.attachments_json) = 'array'
         THEN revision.attachments_json ELSE '[]'::jsonb END
  ) WITH ORDINALITY AS e(item, position)
  LEFT JOIN public.beacon_room_message_attachment a
    ON a.message_id = f.source_message_id AND a.id = e.item->>'id'
      AND a.kind = 2 AND e.item->>'kind' = '2'
  GROUP BY revision.id
  HAVING bool_or(a.file_url <> '' AND COALESCE(e.item->>'fileKey', '') = '')
) updated
WHERE r.id = updated.id
''',
  '''
CREATE INDEX beacon_fact_card_revision_attachment_refs_idx
ON public.beacon_fact_card_revision USING gin (attachments_json jsonb_path_ops)
''',
  '''
CREATE INDEX beacon_room_message_attachment_file_url_idx
ON public.beacon_room_message_attachment (file_url) WHERE file_url IS NOT NULL
''',
  '''
CREATE INDEX beacon_room_message_attachment_image_id_idx
ON public.beacon_room_message_attachment (image_id) WHERE image_id IS NOT NULL
''',
  '''
CREATE TABLE public.room_file_upload (
  token text PRIMARY KEY,
  object_key text NOT NULL,
  expires_at timestamptz NOT NULL DEFAULT (clock_timestamp() + interval '10 minutes')
)
''',
  '''
CREATE INDEX room_file_upload_key_expiry_idx ON public.room_file_upload (object_key, expires_at)
''',
  '''CREATE INDEX room_file_upload_expiry_idx ON public.room_file_upload (expires_at)''',
  r'''
CREATE FUNCTION public.reserve_room_file_upload(p_key text, p_token text)
RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
  PERFORM public.lock_private_object_gc_key(p_key);
  IF EXISTS (
    SELECT 1 FROM public.private_object_gc
    WHERE object_key = p_key AND lease_owner IS NOT NULL
  ) THEN
    RETURN false;
  END IF;
  INSERT INTO public.room_file_upload (token, object_key) VALUES (p_token, p_key);
  RETURN true;
END;
$$
''',
]);
