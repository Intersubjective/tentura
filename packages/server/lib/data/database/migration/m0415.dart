part of '_migrations.dart';

/// A pending statement review is one Activity receipt per revision. It is
/// `withheld` while its author is invisible to the subject: no reader finds
/// it, but it keeps its identity, its seen state and its single alert.
final m0415 = Migration('0415', [
  '''
ALTER TABLE public.notification_outbox
  ADD COLUMN withheld boolean NOT NULL DEFAULT false
''',
  m0342.statements[1].replaceFirst(
    "'request_forward_lapsed'",
    "'request_forward_lapsed', 'statement_review_requested'",
  ),
  '''
CREATE UNIQUE INDEX notification_outbox__statement_review
ON public.notification_outbox (account_id, target_entity_id)
WHERE presentation_key = 'statement_review_requested'
''',
  m0342.statements[2]
      .replaceFirst(
        'WHERE n.account_id = p_account_id',
        'WHERE n.account_id = p_account_id\n    AND NOT n.withheld',
      )
      .replaceFirst(
        "'request_forward_lapsed'",
        "'request_forward_lapsed', 'statement_review_requested'",
      ),
  // Withholding and showing a receipt are changes its account must refetch.
  m0360.statements.single
      .replaceFirst(
        'old_row.access_policy\n',
        'old_row.access_policy,\n        old_row.withheld\n',
      )
      .replaceFirst(
        'new_row.access_policy\n',
        'new_row.access_policy,\n        new_row.withheld\n',
      ),
  // The end of a receipt its account cannot see must not hint that it existed.
  r'''
CREATE OR REPLACE FUNCTION public.notify_notification_outbox_delete() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
  affected_account_id text;
BEGIN
  FOR affected_account_id IN
    SELECT DISTINCT account_id
    FROM old_rows
    WHERE account_id IS NOT NULL AND account_id <> '' AND NOT withheld
    ORDER BY account_id
  LOOP
    PERFORM public.emit_realtime_entity_change(
      'notification',
      affected_account_id,
      'delete',
      ARRAY[affected_account_id]
    );
  END LOOP;
  RETURN NULL;
EXCEPTION
  WHEN OTHERS THEN
    RAISE WARNING
      'notify_notification_outbox_delete failed without aborting write: %',
      SQLERRM;
    RETURN NULL;
END;
$$
''',
]);
