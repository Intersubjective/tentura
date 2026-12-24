part of '_migrations.dart';

/// `post_my_posts` and `person_bond_peers` start from the viewer's own rows and
/// run their visibility and block checks on those only.
///
/// The array forms are deliberate: a plain comparison is cheaper than the
/// checks, so it filters first whatever the plan, and it reaches inside the
/// `beacon_member` view. A join does not, and the view would then call
/// `block_hides` for every member in the database.
final m0418 = Migration('0418', [
  r'''
CREATE OR REPLACE FUNCTION public.post_my_posts(p_viewer text)
RETURNS TABLE (
  id text, author_id text, author_name text, author_image_id text,
  root_excerpt text, last_message_excerpt text,
  last_message_at timestamp with time zone,
  last_activity_at timestamp with time zone,
  pinned_at timestamp with time zone, muted_until timestamp with time zone,
  unread_count integer, is_author boolean, status smallint,
  expires_at timestamp with time zone, last_message_id text
)
LANGUAGE sql STABLE AS $$
  SELECT b.id, b.user_id, u.display_name, u.image_id::text,
         left(coalesce(root.body, CASE WHEN b.status = 3 THEN b.description END), 280),
         left(latest.body, 280), latest.created_at,
         b.last_activity_at, pin.pinned_at, mute.muted_until,
         CASE WHEN b.status = 3 THEN 0 ELSE
         (SELECT count(*)::integer FROM public.beacon_room_message m
          WHERE m.beacon_id = b.id AND m.thread_item_id IS NULL
            AND m.author_id <> p_viewer
            AND m.system_message_kind IS NULL
            AND (m.semantic_marker IS NULL OR m.semantic_marker NOT IN (2, 3, 10, 11, 20))
            AND (seen.last_seen_at IS NULL OR m.created_at > seen.last_seen_at)) END,
         b.user_id = p_viewer,
         b.status, b.expires_at, latest.id
  FROM public.beacon b
  JOIN public."user" u ON u.id = b.user_id
  LEFT JOIN public.beacon_room_message root
    ON root.id = b.post_root_message_id AND root.beacon_id = b.id
  LEFT JOIN LATERAL (
    SELECT m.id, m.body, m.created_at FROM public.beacon_room_message m
    WHERE m.beacon_id = b.id AND m.thread_item_id IS NULL
      AND m.system_message_kind IS NULL
      AND (m.semantic_marker IS NULL OR m.semantic_marker NOT IN (2, 3, 10, 11, 20))
    ORDER BY m.created_at DESC, m.id DESC LIMIT 1
  ) latest ON true
  LEFT JOIN public.beacon_pinned pin
    ON pin.beacon_id = b.id AND pin.user_id = p_viewer
  LEFT JOIN public.notification_beacon_mute mute
    ON mute.beacon_id = b.id AND mute.account_id = p_viewer
  LEFT JOIN public.beacon_room_seen seen
    ON seen.beacon_id = b.id AND seen.user_id = p_viewer
      AND seen.thread_item_id IS NULL
  WHERE b.kind = 1
    AND (b.status IN (0, 6) OR (b.status = 3 AND b.user_id = p_viewer))
    AND b.id = ANY(ARRAY(
      SELECT own.id FROM public.beacon own
      WHERE own.user_id = p_viewer AND own.kind = 1
      UNION
      SELECT bp.beacon_id FROM public.beacon_participant bp
      WHERE bp.user_id = p_viewer AND bp.role = 6 AND bp.room_access = 3
    ))
    AND public.beacon_can_read_content(b.id, p_viewer)
$$
''',
  r'''
CREATE OR REPLACE FUNCTION public.person_bond_peers(p_viewer_id text) RETURNS TABLE(peer_id text)
    LANGUAGE sql STABLE
    AS $$
WITH live_requests AS MATERIALIZED (
  SELECT ma.beacon_id AS id
  FROM public.beacon_member ma
  WHERE ma.user_id = p_viewer_id
    -- Live Requests the viewer has any row on; the view decides membership.
    AND ma.beacon_id = ANY(ARRAY(
      SELECT b.id FROM public.beacon b
      WHERE b.kind = 0
        AND b.status IN (0, 5, 7, 8)
        AND b.id = ANY(ARRAY(
          SELECT own.id FROM public.beacon own WHERE own.user_id = p_viewer_id
          UNION
          SELECT bs.beacon_id FROM public.beacon_steward bs
          WHERE bs.user_id = p_viewer_id
          UNION
          SELECT bp.beacon_id FROM public.beacon_participant bp
          WHERE bp.user_id = p_viewer_id
        ))
    ))
),
co_members AS MATERIALIZED (
  SELECT DISTINCT mb.user_id
  FROM public.beacon_member mb
  WHERE mb.beacon_id = ANY(ARRAY(SELECT id FROM live_requests))
    AND mb.user_id <> p_viewer_id
)
SELECT c.user_id::text
FROM co_members c
WHERE NOT public.block_hides(p_viewer_id, c.user_id);
$$
''',
]);
