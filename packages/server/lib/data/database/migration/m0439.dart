part of '_migrations.dart';

/// The activation row serializes each viewer's writes. Keep the original
/// response independently of snapshot expiry and subsequent mark deletion.
final m0439 = Migration('0439', [
  '''
ALTER TABLE public.dashboard_activation
ADD COLUMN revision bigint NOT NULL DEFAULT 0
''',
  '''
ALTER TABLE public.dashboard_event_read
ADD COLUMN undoable boolean NOT NULL DEFAULT false
''',
  '''
CREATE TABLE public.dashboard_read_operation (
  viewer_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  operation_id text NOT NULL,
  receipt text NOT NULL UNIQUE DEFAULT gen_random_uuid()::text,
  revision bigint NOT NULL,
  undone boolean NOT NULL DEFAULT false,
  PRIMARY KEY (viewer_id, operation_id)
)
''',
]);
