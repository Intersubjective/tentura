part of '_migrations.dart';

/// Stores an owner-only removal request on the saved entry.
final m0352 = Migration('0352', [
  '''
ALTER TABLE public.phantom ADD COLUMN removal_requested_at timestamptz
''',
]);
