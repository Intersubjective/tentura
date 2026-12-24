part of '_migrations.dart';

final m0376 = Migration('0376', [
  '''
ALTER TABLE public.agent_grant
  ADD COLUMN version uuid NOT NULL DEFAULT gen_random_uuid()
''',
]);
