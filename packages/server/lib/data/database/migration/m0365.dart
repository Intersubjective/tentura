part of '_migrations.dart';

/// OAuth client and resource registration, consent, and user-owned credentials.
final m0365 = Migration('0365', [
  '''
CREATE TABLE public.agent_client (
  id text PRIMARY KEY,
  kind text NOT NULL CHECK (kind <> ''),
  verified boolean NOT NULL DEFAULT false
)
''',
  '''
CREATE TABLE public.oauth_resource (
  uri text PRIMARY KEY,
  scopes text[] NOT NULL
)
''',
  '''
INSERT INTO public.oauth_resource (uri, scopes)
VALUES ('https://tentura.io/mcp', ARRAY[
  'tentura.read', 'profile.write', 'discussions.read', 'discussions.write',
  'people.write', 'field.write', 'requests.write', 'admission.write', 'trust.write'
])
''',
  '''
CREATE TABLE public.agent_grant (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id text NOT NULL REFERENCES public."user"(id) ON DELETE CASCADE,
  client_id text NOT NULL REFERENCES public.agent_client(id),
  resource text NOT NULL REFERENCES public.oauth_resource(uri),
  scopes text[] NOT NULL,
  policy jsonb NOT NULL CHECK (jsonb_typeof(policy) = 'object'),
  label text NOT NULL,
  terms_version text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  last_used_at timestamptz,
  revoked_at timestamptz
)
''',
  'CREATE INDEX agent_grant_user_idx ON public.agent_grant (user_id)',
  '''
CREATE TABLE public.agent_token_family (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  grant_id uuid NOT NULL REFERENCES public.agent_grant(id) ON DELETE CASCADE,
  resource text NOT NULL REFERENCES public.oauth_resource(uri),
  scopes text[] NOT NULL
)
''',
  'CREATE INDEX agent_token_family_grant_idx ON public.agent_token_family (grant_id)',
  r'''
CREATE TABLE public.agent_token (
  token_hash text PRIMARY KEY CHECK (token_hash ~ '^[0-9a-f]{64}$'),
  family_id uuid NOT NULL REFERENCES public.agent_token_family(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('access', 'refresh')),
  expires_at timestamptz NOT NULL,
  rotated_to text REFERENCES public.agent_token(token_hash) ON DELETE SET NULL,
  grace_until timestamptz,
  encrypted_grace_response bytea,
  spent_at timestamptz
)
''',
  'CREATE INDEX agent_token_family_idx ON public.agent_token (family_id)',
  'CREATE INDEX agent_token_rotated_to_idx ON public.agent_token (rotated_to)',
  r'''
CREATE TABLE public.agent_auth_code (
  code_hash text PRIMARY KEY CHECK (code_hash ~ '^[0-9a-f]{64}$'),
  grant_id uuid NOT NULL REFERENCES public.agent_grant(id) ON DELETE CASCADE,
  client_id text NOT NULL REFERENCES public.agent_client(id),
  redirect_uri text NOT NULL,
  code_challenge text NOT NULL,
  resource text NOT NULL REFERENCES public.oauth_resource(uri),
  scopes text[] NOT NULL,
  expires_at timestamptz NOT NULL,
  used_at timestamptz
)
''',
  'CREATE INDEX agent_auth_code_grant_idx ON public.agent_auth_code (grant_id)',
  r'''
CREATE TABLE public.oauth_authorize_tx (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  client_id text NOT NULL REFERENCES public.agent_client(id),
  redirect_uri text NOT NULL,
  state text NOT NULL,
  code_challenge text NOT NULL,
  resource text NOT NULL REFERENCES public.oauth_resource(uri),
  scopes text[] NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  session_id text REFERENCES public.account_session(id) ON DELETE CASCADE,
  user_id text REFERENCES public."user"(id) ON DELETE CASCADE,
  csrf_hash text CHECK (csrf_hash ~ '^[0-9a-f]{64}$'),
  CHECK (num_nonnulls(session_id, user_id, csrf_hash) IN (0, 3))
)
''',
  'CREATE INDEX oauth_authorize_tx_user_idx ON public.oauth_authorize_tx (user_id)',
  'CREATE INDEX oauth_authorize_tx_session_idx ON public.oauth_authorize_tx (session_id)',
  '''
CREATE TABLE public.oauth_rate_limit (
  bucket text NOT NULL,
  subject_key text NOT NULL,
  window_start timestamptz NOT NULL,
  count integer NOT NULL CHECK (count >= 0),
  PRIMARY KEY (bucket, subject_key, window_start)
)
''',
]);
