part of '_migrations.dart';

/// Per-grant MCP limits and the rolling count of completed forward recipients.
final m0373 = Migration('0373', [
  '''
CREATE TABLE public.agent_budget_usage (
  grant_id uuid NOT NULL REFERENCES public.agent_grant(id) ON DELETE CASCADE,
  utc_day date NOT NULL,
  units bigint NOT NULL CHECK (units >= 0),
  PRIMARY KEY (grant_id, utc_day)
)
''',
  '''
CREATE TABLE public.agent_call_window (
  grant_id uuid PRIMARY KEY REFERENCES public.agent_grant(id) ON DELETE CASCADE,
  utc_minute bigint NOT NULL,
  calls integer NOT NULL CHECK (calls BETWEEN 1 AND 120)
)
''',
  '''
CREATE TABLE public.agent_forward_window (
  grant_id uuid NOT NULL REFERENCES public.agent_grant(id) ON DELETE CASCADE,
  forwarded_at timestamptz NOT NULL,
  recipients bigint NOT NULL CHECK (recipients > 0),
  PRIMARY KEY (grant_id, forwarded_at)
)
''',
]);
