part of '_migrations.dart';

/// Onboarding runs an assistant resumes across sessions. The run and item
/// keys are opaque assistant input: only owner-scoped digests are stored, and
/// nothing of an external draft is kept.
final m0399 = Migration('0399', [
  r'''
CREATE TABLE public.agent_onboarding_run (
  owner_id text NOT NULL REFERENCES public."user" (id) ON DELETE CASCADE,
  run_digest text NOT NULL CHECK (run_digest ~ '^[0-9a-f]{64}$'),
  revision bigint NOT NULL DEFAULT 0 CHECK (revision >= 0),
  lease_until timestamptz,
  post_id text,
  post_digest text CHECK (post_digest ~ '^[0-9a-f]{64}$'),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (owner_id, run_digest),
  CHECK ((post_id IS NULL) = (post_digest IS NULL))
)
''',
  r'''
CREATE TABLE public.agent_onboarding_item (
  owner_id text NOT NULL,
  run_digest text NOT NULL,
  item_digest text NOT NULL CHECK (item_digest ~ '^[0-9a-f]{64}$'),
  person_id text CHECK (person_id ~ '^(PH|U)[0-9a-f]{12}$'),
  invitation_digest text CHECK (invitation_digest ~ '^[0-9a-f]{64}$'),
  tag_ids text[],
  note_digest text CHECK (note_digest ~ '^[0-9a-f]{64}$'),
  arranged boolean NOT NULL DEFAULT false,
  anchor_x double precision,
  anchor_y double precision,
  report_digest text CHECK (report_digest ~ '^[0-9a-f]{64}$'),
  changed_revision bigint NOT NULL DEFAULT 0 CHECK (changed_revision >= 0),
  PRIMARY KEY (owner_id, run_digest, item_digest),
  FOREIGN KEY (owner_id, run_digest)
    REFERENCES public.agent_onboarding_run (owner_id, run_digest)
    ON DELETE CASCADE,
  CHECK ((anchor_x IS NULL) = (anchor_y IS NULL))
)
''',
  for (final table in const ['agent_onboarding_run', 'agent_onboarding_item'])
    '''
CREATE TRIGGER assert_owner_scope
BEFORE INSERT OR UPDATE ON public.$table
FOR EACH ROW EXECUTE FUNCTION public.assert_owner_scope('owner_id')
''',
]);
