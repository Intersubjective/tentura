part of '_migrations.dart';

final m0358 = Migration('0358', [
  '''
ALTER TABLE public.phantom_import_chunk
  ADD COLUMN checked_email_counts integer[],
  ADD CHECK (
    cardinality(checked_email_counts) = cardinality(created_ids)
    AND array_position(checked_email_counts, NULL) IS NULL
    AND 0 <= ALL (checked_email_counts)
  )
''',
]);
