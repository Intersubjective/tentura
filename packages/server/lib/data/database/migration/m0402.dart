part of '_migrations.dart';

/// What an account last acknowledged of its joiner review: the pending link
/// proposals and map owners it was shown. The review prompts again only when
/// a proposal or owner outside these sets appears.
final m0402 = Migration('0402', [
  '''
CREATE TABLE public.joiner_review_acknowledgement (
  user_id text PRIMARY KEY REFERENCES public."user" (id) ON DELETE CASCADE,
  proposal_ids text[] NOT NULL,
  owner_ids text[] NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
)
''',
]);
