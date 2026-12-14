part of '_migrations.dart';

/// Leave older layouts NULL: only a captured empty array clears magnets.
final m0388 = Migration('0388', [
  '''
ALTER TABLE public.constellation_layout_snapshot
  ADD COLUMN magnets jsonb CHECK (jsonb_typeof(magnets) = 'array')
''',
]);
