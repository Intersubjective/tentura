part of '_migrations.dart';

// The safe event upper can predate the actual check-in, so track idle time
// independently. Existing windows get one expiry interval from migration.
final m0393 = Migration('0393', [
  '''
ALTER TABLE public.agent_attention_window
  ADD COLUMN last_fetched_at timestamptz NOT NULL DEFAULT now()
''',
]);
