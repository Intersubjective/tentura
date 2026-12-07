part of '_migrations.dart';

final m0369 = Migration('0369', [
  '''
ALTER TABLE public.oauth_authorize_tx
  ADD COLUMN profile_setup_user_id text REFERENCES public."user"(id) ON DELETE SET NULL
''',
]);
