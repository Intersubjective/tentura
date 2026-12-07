part of '_migrations.dart';

/// Store registration metadata and activity for OAuth clients.
final m0366 = Migration('0366', [
  '''
ALTER TABLE public.agent_client
  ADD COLUMN client_name text,
  ADD COLUMN redirect_uris text[],
  ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN last_used_at timestamptz
''',
]);
