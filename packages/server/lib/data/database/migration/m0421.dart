part of '_migrations.dart';

/// The weekly limit survives removal of a statement. Coverage belongs to the
/// immutable revision, not its Activity receipt or the time it became visible.
/// The claim precedes the send and limits summaries only; the sent time follows
/// a successful send and counts toward the account's digest cadence.
final m0421 = Migration('0421', [
  '''
ALTER TABLE public.notification_preference
  ADD COLUMN statement_review_digest boolean NOT NULL DEFAULT false,
  ADD COLUMN last_statement_review_digest_at timestamptz,
  ADD COLUMN statement_review_digest_sent_at timestamptz
''',
  '''
CREATE TABLE public.statement_review_digest_receipt (
  revision_id text PRIMARY KEY REFERENCES public.statement_revision(id) ON DELETE CASCADE
)
''',
  'REVOKE ALL ON public.statement_review_digest_receipt FROM PUBLIC',
]);
