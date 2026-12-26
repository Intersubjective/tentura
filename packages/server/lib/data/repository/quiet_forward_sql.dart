/// Every quiet in force. A null `kind` covers every kind. One whose time is
/// over no longer counts, though the worker has yet to end it.
const activeQuietsSql = '''
SELECT viewer_id, offer_id, sender_id, kind, started_at, ends_at
FROM public.quiet_forward_timed t
WHERE ends_at > now()
  AND NOT EXISTS (
    SELECT 1 FROM public.quiet_forward_manual m
    WHERE m.viewer_id = t.viewer_id AND m.sender_id = t.sender_id)
UNION ALL
SELECT viewer_id, NULL, sender_id, NULL, started_at, NULL
FROM public.quiet_forward_manual
''';

/// The `quiet_delivery` stamp of an ordinary forward of item `$1` by sender
/// `$2` to `r.recipient_id`, inserted now. An author invitation is never quiet.
const quietDeliverySql =
    '''
EXISTS (
  SELECT 1 FROM ($activeQuietsSql) quiet
  JOIN public.beacon item ON item.id = \$1
  WHERE quiet.viewer_id = r.recipient_id AND quiet.sender_id = \$2
    AND (quiet.kind IS NULL OR quiet.kind = item.kind)
)''';
