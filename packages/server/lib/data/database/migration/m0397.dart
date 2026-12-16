part of '_migrations.dart';

/// Existing selections and confirmations retain their named attribution.
final m0397 = Migration('0397', [
  for (final table in [
    'beacon_closure_acknowledgement',
    'person_capability_event',
  ])
    '''
ALTER TABLE public.$table
  ADD COLUMN attribution text NOT NULL DEFAULT 'named'
  CHECK (attribution IN ('named', 'anonymous'))
''',
]);
