part of '_migrations.dart';

/// Durable agent write claims and the effects recorded by each committed chunk.
final m0371 = Migration('0371', [
  r'''
CREATE TABLE public.agent_operation (
  grant_id uuid NOT NULL REFERENCES public.agent_grant(id) ON DELETE CASCADE,
  tool text NOT NULL CHECK (tool ~ '^[a-z][a-z0-9_]{0,95}$'),
  operation_id text NOT NULL CHECK (operation_id ~ '^[A-Za-z0-9_-]{1,128}$'),
  args_hash char(64) NOT NULL CHECK (args_hash ~ '^[a-f0-9]{64}$'),
  state text NOT NULL CHECK (state IN ('awaiting_confirmation', 'running', 'done', 'partial', 'failed')),
  result jsonb CHECK (jsonb_typeof(result) = 'object'),
  undo_handle uuid,
  confirmation_path text CHECK (confirmation_path IN ('form', 'confirm_id')),
  lease_until timestamptz,
  fence bigint NOT NULL CHECK (fence >= 0),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (grant_id, tool, operation_id),
  CHECK ((state = 'running') = (lease_until IS NOT NULL)),
  CHECK ((state = 'done') = (result IS NOT NULL))
)
''',
  r'''
CREATE TABLE public.agent_operation_effect (
  grant_id uuid NOT NULL,
  tool text NOT NULL,
  operation_id text NOT NULL,
  chunk_index integer NOT NULL CHECK (chunk_index >= 0),
  effect_index integer NOT NULL CHECK (effect_index >= 0),
  entity_kind text NOT NULL CHECK (entity_kind IN (
    'user', 'phantom', 'contact', 'tag', 'request', 'post', 'message',
    'invitation', 'anchor', 'tie', 'vote', 'admission', 'item', 'profile'
  )),
  entity_id text NOT NULL CHECK (entity_id ~
    '^([A-Z]{1,4}[0-9a-f]{12}|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})$'),
  outcome text NOT NULL CHECK (outcome IN (
    'created', 'updated', 'deleted', 'skipped', 'failed', 'linked',
    'unlinked', 'revoked', 'accepted', 'declined', 'queued'
  )),
  PRIMARY KEY (grant_id, tool, operation_id, chunk_index, effect_index),
  FOREIGN KEY (grant_id, tool, operation_id)
    REFERENCES public.agent_operation(grant_id, tool, operation_id) ON DELETE CASCADE
)
''',
]);
