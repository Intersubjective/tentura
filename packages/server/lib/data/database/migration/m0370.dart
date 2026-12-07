part of '_migrations.dart';

/// Keep token-family revocation and each code's issued family durable.
final m0370 = Migration('0370', [
  '''
ALTER TABLE public.agent_token_family ADD COLUMN revoked_at timestamptz
''',
  '''
ALTER TABLE public.agent_auth_code
  ADD COLUMN issued_family_id uuid UNIQUE
    REFERENCES public.agent_token_family(id) ON DELETE SET NULL,
  ADD CONSTRAINT agent_auth_code_issued_only_when_used
    CHECK (issued_family_id IS NULL OR used_at IS NOT NULL)
''',
]);
