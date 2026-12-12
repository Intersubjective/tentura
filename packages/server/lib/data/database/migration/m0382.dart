part of '_migrations.dart';

/// Existing matches are not creations. Preserve their chunk positions so a
/// retry can reconstruct mixed results without matching its own new rows.
final m0382 = Migration('0382', [
  '''
ALTER TABLE public.phantom_import_chunk
  ADD COLUMN existing_ids text[] NOT NULL DEFAULT '{}'
''',
]);
