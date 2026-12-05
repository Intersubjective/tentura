part of '_migrations.dart';

/// The sender's own cancelled forward can retain the account name in history
/// after the sender blocks the recipient. The user relationship stays private.
final m0362 = Migration('0362', [
  r'''
CREATE FUNCTION public.blocked_forward_recipient_name(
  edge_row public.beacon_forward_edge,
  hasura_session json
) RETURNS text
LANGUAGE sql STABLE
AS $$
  SELECT recipient.display_name
  FROM public."user" AS recipient
  WHERE recipient.id = edge_row.recipient_id
    AND edge_row.cancelled_at IS NOT NULL
    AND edge_row.sender_id = hasura_session->>'x-hasura-user-id'
    AND EXISTS (
      SELECT 1
      FROM public.user_block AS block
      WHERE block.blocker_id = edge_row.sender_id
        AND block.blocked_id = edge_row.recipient_id
        AND block.origin_id = block.blocked_id
    )
$$
''',
]);
