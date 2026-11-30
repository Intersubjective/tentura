part of '_migrations.dart';

/// Preserve the selected calendar day separately from the reminder instant.
final m0349 = Migration('0349', [
  '''
ALTER TABLE public.beacon
  ADD COLUMN deadline_date date,
  ADD CONSTRAINT beacon_deadline_date_shape_ck
    CHECK (deadline_date IS NULL OR (start_at IS NULL AND end_at IS NOT NULL));
''',
]);
