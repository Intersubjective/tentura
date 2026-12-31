part of '_migrations.dart';

/// Undo expires independently of the durable idempotency record. Retain the
/// source selection as provenance, not as a foreign key: pruning selections
/// must not delete receipts or shorten an already recorded undo window.
final m0441 = Migration('0441', [
  '''
ALTER TABLE public.dashboard_read_operation
  ADD COLUMN source_selection text,
  ADD COLUMN undo_expires_at timestamptz NOT NULL DEFAULT '-infinity'
''',
]);
