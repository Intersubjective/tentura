part of '_migrations.dart';

/// A return note is one Activity receipt per reviewed revision, for the author
/// alone. Like a pending review it is `withheld` while the two people do not
/// see each other.
final m0419 = Migration('0419', [
  '''
CREATE UNIQUE INDEX notification_outbox__statement_response
ON public.notification_outbox (account_id, target_entity_id)
WHERE presentation_key = 'statement_response'
''',
  for (final index in [5, 6])
    m0416.statements[index].replaceFirst(
      "'feedback_prompt'",
      "'feedback_prompt', 'statement_response'",
    ),
]);
