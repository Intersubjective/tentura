part of '_migrations.dart';

/// The Field activity read looks for the reactions of the last day. They carry
/// no Request id, so it finds them by time.
final m0434 = Migration('0434', [
  '''
CREATE INDEX beacon_room_message_reaction_created_at_idx
  ON public.beacon_room_message_reaction (created_at)
''',
]);
