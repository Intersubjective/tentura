part of '_migrations.dart';

/// Deliver decisions through the same private, expiring receipt as a note.
/// Keep the disclosure rule on the decision: deleting the receipt must not
/// turn a reviewed card back into a pending one or reveal old silent declines.
final m0444 = Migration('0444', [
  'ALTER TABLE public.statement_response ALTER COLUMN body DROP NOT NULL',
  '''
ALTER TABLE public.statement_decision
  ADD COLUMN shared_with_author boolean NOT NULL DEFAULT true
''',
  '''
UPDATE public.statement_decision d SET shared_with_author = false
WHERE decision = 'declined' AND NOT EXISTS (
  SELECT 1 FROM public.statement_response r
  WHERE r.statement_id = d.statement_id AND r.revision_id = d.revision_id
)
''',
]);
