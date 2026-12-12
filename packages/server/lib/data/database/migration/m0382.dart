part of '_migrations.dart';

/// A personal archive lasts until fresh activity is directed at that helper.
/// Clear it in the source transaction, so the existing realtime invalidation
/// sees the new projection and another archive can use a fresh timestamp.
final m0382 = Migration('0382', [
  r'''
CREATE FUNCTION public.resurface_archived_help_offer(
  request_id text, recipient_id text, activity_at timestamptz
) RETURNS void LANGUAGE sql AS $$
  DELETE FROM public.beacon_archived a
  USING public.beacon b, public.beacon_help_offer h
  WHERE a.beacon_id = request_id
    AND a.user_id = recipient_id
    AND a.archived_at < activity_at
    AND b.id = a.beacon_id
    AND b.kind = 0 AND b.status IN (0, 5, 7, 8)
    AND b.user_id <> a.user_id
    AND public.beacon_can_read_content(b.id, a.user_id)
    AND h.beacon_id = a.beacon_id AND h.user_id = a.user_id AND h.status = 0
$$
''',
  r'''
CREATE FUNCTION public.resurface_on_help_offer_response() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  -- A repeated write of the same response is not fresh activity, even if
  -- the upsert assigns it a new timestamp.
  IF TG_OP = 'UPDATE' THEN
    IF NEW.response_type IS NOT DISTINCT FROM OLD.response_type
       AND NEW.author_user_id IS NOT DISTINCT FROM OLD.author_user_id THEN
      RETURN NEW;
    END IF;
  END IF;
  IF NEW.author_user_id IS NOT NULL AND NEW.author_user_id <> NEW.offer_user_id THEN
    PERFORM public.resurface_archived_help_offer(
      NEW.offer_beacon_id, NEW.offer_user_id, NEW.updated_at
    );
  END IF;
  RETURN NEW;
END;
$$
''',
  '''
CREATE TRIGGER resurface_on_help_offer_response
AFTER INSERT OR UPDATE OF updated_at ON public.beacon_help_offer_coordination
FOR EACH ROW EXECUTE FUNCTION public.resurface_on_help_offer_response()
''',
  r'''
CREATE FUNCTION public.resurface_on_directed_request_activity() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  PERFORM public.resurface_archived_help_offer(
    NEW.beacon_id, NEW.target_user_id, NEW.created_at
  );
  RETURN NEW;
END;
$$
''',
  '''
CREATE TRIGGER resurface_on_directed_request_activity
AFTER INSERT ON public.beacon_activity_event
FOR EACH ROW WHEN (NEW.target_user_id IS NOT NULL AND NEW.actor_id <> NEW.target_user_id)
EXECUTE FUNCTION public.resurface_on_directed_request_activity()
''',
  r'''
CREATE FUNCTION public.resurface_on_directed_discussion_message() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  -- Use the existing visibility-checked mention/reply recipients. A general
  -- room event is separate from Request Questions and has no item scope.
  PERFORM public.resurface_archived_help_offer(
    o.immutable_payload->>'beaconId', NEW.account_id, o.occurred_at
  )
  FROM public.attention_occurrence o
  WHERE o.id = NEW.occurrence_id
    AND o.event_type = 'roomMessagePosted'
    AND o.actor_user_id <> NEW.account_id
    AND o.immutable_payload->>'coordinationItemId' IS NULL
    AND NEW.role_facts->>'canReadBeaconContent' = 'true';
  RETURN NEW;
END;
$$
''',
  '''
CREATE TRIGGER resurface_on_directed_discussion_message
AFTER INSERT ON public.attention_occurrence_recipient
FOR EACH ROW WHEN (NEW.reasons ? 'directedChatTarget')
EXECUTE FUNCTION public.resurface_on_directed_discussion_message()
''',
]);
