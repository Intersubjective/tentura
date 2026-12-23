part of '_migrations.dart';

/// Removal retires one approval, not the author's submission or its response.
final m0414 = Migration('0414', [
  '''
ALTER TABLE public.statement_decision
  ADD COLUMN removed_at timestamptz,
  ADD CHECK (removed_at IS NULL OR decision = 'approved')
''',
]);
