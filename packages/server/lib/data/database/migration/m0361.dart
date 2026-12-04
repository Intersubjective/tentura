part of '_migrations.dart';

/// Withdraw linked forward offers in the direct block transaction.
final m0361 = Migration('0361', [
  '''
CREATE INDEX phantom_pending_forward_offered_pair
ON public.phantom_pending_forward (sender_id, recipient_id)
WHERE state = 'offered'
''',
  r'''
CREATE FUNCTION public.lapse_blocked_forward_offers() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  UPDATE public.phantom_pending_forward
  SET state = 'lapsed', lapse_reason = 'forward_no_longer_allowed', resolved_at = now()
  WHERE state = 'offered'
    AND ((sender_id = NEW.blocker_id AND recipient_id = NEW.blocked_id)
      OR (sender_id = NEW.blocked_id AND recipient_id = NEW.blocker_id));
  RETURN NULL;
END;
$$
''',
  '''
CREATE TRIGGER lapse_blocked_forward_offers
AFTER INSERT ON public.user_block
FOR EACH ROW WHEN (NEW.blocked_id = NEW.origin_id)
EXECUTE FUNCTION public.lapse_blocked_forward_offers()
''',
  '''
UPDATE public.phantom_pending_forward AS f
SET state = 'lapsed', lapse_reason = 'forward_no_longer_allowed', resolved_at = now()
WHERE f.state = 'offered' AND EXISTS (
  SELECT 1 FROM public.user_block AS b
  WHERE b.blocked_id = b.origin_id
    AND ((b.blocker_id = f.sender_id AND b.blocked_id = f.recipient_id)
      OR (b.blocker_id = f.recipient_id AND b.blocked_id = f.sender_id))
)
''',
]);
