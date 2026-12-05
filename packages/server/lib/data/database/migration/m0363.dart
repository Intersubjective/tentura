part of '_migrations.dart';

/// Attribute an unavailable Request to its author for the recipient who
/// blocked them. This projection does not grant access to Request content.
final m0363 = Migration('0363', [
  r'''
CREATE FUNCTION public.blocked_request_author_name(
  edge_row public.beacon_forward_edge,
  hasura_session json
) RETURNS text
LANGUAGE sql STABLE
AS $$
  SELECT author.display_name
  FROM public.beacon AS request
  JOIN public."user" AS author ON author.id = request.user_id
  WHERE request.id = edge_row.beacon_id
    AND request.kind = 0
    AND request.status NOT IN (2, 3)
    AND edge_row.recipient_id = hasura_session->>'x-hasura-user-id'
    AND EXISTS (
      SELECT 1
      FROM public.user_block AS block
      WHERE block.blocker_id = edge_row.recipient_id
        AND block.blocked_id = request.user_id
        AND block.origin_id = block.blocked_id
    )
    AND NOT EXISTS (
      SELECT 1
      FROM public.user_block AS reverse_block
      WHERE reverse_block.blocker_id = request.user_id
        AND reverse_block.blocked_id = edge_row.recipient_id
    )
$$
''',
]);
