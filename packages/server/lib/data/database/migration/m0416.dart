part of '_migrations.dart';

/// Optional feedback after a finalized Request: one prompt per participant and
/// closure epoch, written by the finalizing transaction. Its Activity receipt
/// is projected afterwards and is `withheld` while there is nobody to write
/// about or the viewer has put the card away.
final m0416 = Migration('0416', [
  '''
CREATE TABLE public.feedback_prompt (
  id text PRIMARY KEY DEFAULT gen_random_uuid()::text,
  account_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  beacon_id text NOT NULL,
  epoch integer NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (account_id, beacon_id, epoch),
  FOREIGN KEY (beacon_id, epoch)
    REFERENCES public.beacon_closure (beacon_id, epoch) ON DELETE CASCADE
)
''',
  'CREATE INDEX feedback_prompt_closure ON public.feedback_prompt (beacon_id, epoch)',
  // Later has an end, Dismiss has none.
  '''
CREATE TABLE public.feedback_prompt_action (
  id text PRIMARY KEY DEFAULT gen_random_uuid()::text,
  prompt_id text NOT NULL REFERENCES public.feedback_prompt (id) ON DELETE CASCADE,
  action_key text NOT NULL CHECK (btrim(action_key) <> ''),
  snoozed_until timestamptz,
  created_at timestamptz NOT NULL,
  undone_at timestamptz,
  UNIQUE (prompt_id, action_key),
  CHECK (snoozed_until > created_at)
)
''',
  'REVOKE ALL ON public.feedback_prompt, public.feedback_prompt_action FROM PUBLIC',
  '''
CREATE UNIQUE INDEX notification_outbox__feedback_prompt
ON public.notification_outbox (account_id, target_entity_id)
WHERE presentation_key = 'feedback_prompt'
''',
  for (final index in [1, 3])
    m0415.statements[index].replaceFirst(
      "'statement_review_requested'",
      "'statement_review_requested', 'feedback_prompt'",
    ),
]);
