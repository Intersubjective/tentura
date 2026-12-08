part of '_migrations.dart';

final m0374 = Migration('0374', [
  '''
CREATE TABLE public.account_limit_override (
  user_id text PRIMARY KEY REFERENCES public."user" (id) ON DELETE CASCADE,
  phantom_active_cap integer CHECK (phantom_active_cap BETWEEN 0 AND 350),
  contact_check_daily integer CHECK (contact_check_daily >= 0)
)
''',
]);
