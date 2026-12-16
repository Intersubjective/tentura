part of '_migrations.dart';

/// Attribution of capability confirmations (owner decision 2026-12-16).
///
/// Records written before this column existed were attributed to the author
/// automatically; the author never chose to be named, so they stay anonymous.
/// Forwards (source_type 1) are always named. New confirmations default to
/// 'named' and the author may choose 'anonymous'.
final m0397 = Migration('0397', [
  '''
ALTER TABLE public.beacon_closure_acknowledgement
  ADD COLUMN attribution text NOT NULL DEFAULT 'anonymous'
  CHECK (attribution IN ('named', 'anonymous'))
''',
  '''
ALTER TABLE public.beacon_closure_acknowledgement
  ALTER COLUMN attribution SET DEFAULT 'named'
''',
  '''
ALTER TABLE public.person_capability_event
  ADD COLUMN attribution text NOT NULL DEFAULT 'anonymous'
  CHECK (attribution IN ('named', 'anonymous'))
''',
  '''
UPDATE public.person_capability_event
  SET attribution = 'named'
  WHERE source_type = 1
''',
  '''
ALTER TABLE public.person_capability_event
  ALTER COLUMN attribution SET DEFAULT 'named'
''',
]);
