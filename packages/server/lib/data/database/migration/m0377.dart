part of '_migrations.dart';

final m0377 = Migration('0377', [
  '''
INSERT INTO public.agent_client (id, kind, client_name)
VALUES ('qa-dev-operator', 'dev', 'QA dev operator')
''',
  '''
CREATE TABLE public.dev_puppet (
  user_id text PRIMARY KEY REFERENCES public."user" (id) ON DELETE CASCADE,
  grant_id uuid NOT NULL UNIQUE REFERENCES public.agent_grant (id) ON DELETE CASCADE,
  run_id text NOT NULL,
  key text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (run_id, key)
)
''',
  r'''
CREATE TABLE public.dev_login_link (
  token_hash text PRIMARY KEY CHECK (token_hash ~ '^[0-9a-f]{64}$'),
  user_id text NOT NULL REFERENCES public."user" (id) ON DELETE CASCADE,
  expires_at timestamptz NOT NULL,
  used_at timestamptz
)
''',
  'CREATE INDEX dev_login_link_user_id_idx ON public.dev_login_link (user_id)',
]);
