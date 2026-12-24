part of '_migrations.dart';

/// A grant may have several independent check-ins in flight. Only the server
/// advances their cursors; a client cannot skip ahead to the last page.
final m0390 = Migration('0390', [
  '''
CREATE TABLE public.agent_attention_checkpoint (
  grant_id uuid PRIMARY KEY REFERENCES public.agent_grant(id) ON DELETE CASCADE,
  upper timestamptz NOT NULL,
  boundary_ids jsonb NOT NULL
)
''',
  '''
CREATE TABLE public.agent_attention_window (
  grant_id uuid NOT NULL REFERENCES public.agent_grant(id) ON DELETE CASCADE,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  lower timestamptz NOT NULL,
  upper timestamptz NOT NULL,
  previous_ids jsonb NOT NULL,
  boundary_ids jsonb NOT NULL,
  after_at timestamptz NOT NULL DEFAULT '-infinity',
  after_id text NOT NULL DEFAULT '',
  cursor uuid,
  PRIMARY KEY (grant_id, id)
)
''',
]);
