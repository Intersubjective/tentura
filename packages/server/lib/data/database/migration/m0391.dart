part of '_migrations.dart';

/// The public attribution survives deletion of the private grant reference.
final m0391 = Migration('0391', [
  '''
ALTER TABLE public.beacon_room_message
  ADD COLUMN via_agent boolean NOT NULL DEFAULT false,
  ADD COLUMN via_agent_grant_id uuid REFERENCES public.agent_grant(id) ON DELETE SET NULL
''',
  '''
CREATE INDEX beacon_room_message_agent_grant_idx
  ON public.beacon_room_message (via_agent_grant_id) WHERE via_agent_grant_id IS NOT NULL
''',
]);
