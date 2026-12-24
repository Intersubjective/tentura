part of '_migrations.dart';

/// The operation id is scoped to a grant, not globally unique.
final m0389 = Migration('0389', [
  for (final table in ['beacon_forward_edge', 'phantom_pending_forward'])
    '''
ALTER TABLE public.$table
  ADD COLUMN preapproved_at timestamptz,
  ADD COLUMN preapproved_by_operation text,
  ADD COLUMN preapproved_by_grant uuid,
  ADD COLUMN preapproval_consumed_at timestamptz,
  ADD COLUMN preapproval_revoked_at timestamptz,
  ADD CHECK (preapproved_at IS NOT NULL OR
    (preapproved_by_operation IS NULL AND preapproved_by_grant IS NULL AND
     preapproval_consumed_at IS NULL AND preapproval_revoked_at IS NULL)),
  ADD CHECK (preapproval_consumed_at IS NULL OR preapproval_revoked_at IS NULL)
''',
]);
