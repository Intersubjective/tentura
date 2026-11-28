part of '_migrations.dart';

final m0347 = Migration('0347', [
  '''
ALTER TABLE public.phantom_contact_point
  ADD COLUMN ordinal bigint GENERATED ALWAYS AS IDENTITY,
  DROP CONSTRAINT phantom_contact_point_pkey,
  ADD PRIMARY KEY (phantom_id, kind, ordinal)
''',
]);
