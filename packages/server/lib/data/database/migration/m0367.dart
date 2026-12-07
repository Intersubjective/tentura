part of '_migrations.dart';

/// Store optional OAuth logos and the expiry of fetched CIMD metadata.
final m0367 = Migration('0367', [
  '''
ALTER TABLE public.agent_client
  ADD COLUMN logo_uri text,
  ADD COLUMN metadata_expires_at timestamptz
''',
]);
