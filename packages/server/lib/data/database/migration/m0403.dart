part of '_migrations.dart';

/// Dismissing a proposal from review is distinct from merely marking the
/// screen seen. It remains pending and answerable by the same account.
final m0403 = Migration('0403', [
  '''
ALTER TABLE public.joiner_review_acknowledgement
  ADD COLUMN dismissed_proposal_ids text[] NOT NULL DEFAULT '{}'
''',
]);
