part of '_migrations.dart';

/// Bind new replay records to the submission. Legacy records expire normally
/// but cannot be replayed because their original payload is unknown.
final m0350 = Migration('0350', [
  '''
ALTER TABLE public.phantom_import_chunk
  ADD COLUMN payload_digest text,
  ADD COLUMN created_at timestamptz NOT NULL DEFAULT now()
''',
  '''
CREATE INDEX phantom_import_chunk_expiry_idx
  ON public.phantom_import_chunk (created_at)
''',
]);
