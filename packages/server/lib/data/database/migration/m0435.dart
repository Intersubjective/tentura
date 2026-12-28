part of '_migrations.dart';

/// A change of what is published about a person sends a `profile` hint for
/// them, so whoever has their profile open reloads its statements. Submissions,
/// declines and changes of unpublished text stay silent. The hint never names
/// the actor: its recipients may not see who wrote the statement. It skips an
/// author who is not the subject: no profile list shows them their own words,
/// and a hint would tell them the subject's decision.
final m0435 = Migration('0435', [
  r'''
CREATE FUNCTION public.notify_published_statements_change(
  p_subject_id text, p_author_id text
) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  actor text := current_setting('tentura.mutating_user_id', true);
BEGIN
  PERFORM set_config('tentura.mutating_user_id', '', true);
  PERFORM public.emit_realtime_entity_change(
    'profile', p_subject_id, 'update',
    ARRAY(
      SELECT recipient
      FROM unnest(public.realtime_subject_recipients(ARRAY[p_subject_id])) AS recipient
      WHERE recipient <> p_author_id OR p_author_id = p_subject_id
    )
  );
  PERFORM set_config('tentura.mutating_user_id', COALESCE(actor, ''), true);
END
$$
''',
  // Approval, and its removal.
  r'''
CREATE FUNCTION public.notify_statement_approval_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  PERFORM public.notify_published_statements_change(s.subject_id, s.author_id)
  FROM public.attributed_statement s WHERE s.id = NEW.statement_id;
  RETURN NULL;
END
$$
''',
  '''
CREATE TRIGGER notify_statement_approval
AFTER INSERT OR UPDATE OF removed_at ON public.statement_decision
FOR EACH ROW WHEN (NEW.decision = 'approved')
EXECUTE FUNCTION public.notify_statement_approval_change()
''',
  // An edit or withdrawal takes down the revision that was published.
  r'''
CREATE FUNCTION public.notify_statement_retraction() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.withdrawn_at IS NULL AND EXISTS (
    SELECT 1 FROM public.statement_decision d
    WHERE d.statement_id = OLD.id AND d.revision_id = OLD.current_revision_id
      AND d.decision = 'approved' AND d.removed_at IS NULL
  ) THEN
    PERFORM public.notify_published_statements_change(OLD.subject_id, OLD.author_id);
  END IF;
  RETURN NULL;
END
$$
''',
  '''
CREATE TRIGGER notify_statement_retraction
AFTER UPDATE OF current_revision_id, withdrawn_at ON public.attributed_statement
FOR EACH ROW EXECUTE FUNCTION public.notify_statement_retraction()
''',
]);
