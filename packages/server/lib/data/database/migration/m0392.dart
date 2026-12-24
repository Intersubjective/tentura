part of '_migrations.dart';

/// The MCP replay key is only unique within a tool and grant. Give the human
/// activity API its own stable identifier and keep undo separate from replay.
final m0392 = Migration('0392', [
  '''
ALTER TABLE public.agent_operation
  ADD COLUMN id uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
  ADD COLUMN undone_at timestamptz
''',
  '''
CREATE INDEX agent_operation_history_idx
  ON public.agent_operation (grant_id, created_at DESC, id DESC) WHERE state = 'done'
''',
]);
