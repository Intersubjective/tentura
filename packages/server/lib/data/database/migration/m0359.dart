part of '_migrations.dart';

/// A claim with pending Request forwards creates trust only after the merge.
final m0359 = Migration('0359', [
  '''
ALTER TABLE public.phantom_merge_job
  ADD COLUMN connect_after_merge boolean NOT NULL DEFAULT false,
  ADD CONSTRAINT phantom_merge_job_connection_origin
    CHECK (NOT connect_after_merge OR origin = 2)
''',
]);
