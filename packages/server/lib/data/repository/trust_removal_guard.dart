import 'package:tentura_server/domain/exception.dart';

import '../database/tentura_db.dart';

/// Must run in the write transaction, before changing a vote. Lock the votes
/// that can keep either person connected, not just the pair being removed.
/// Two withdrawals with a common endpoint thus serialize even across pairs.
Future<void> guardTrustRemoval(
  TenturaDb db,
  String subject,
  String object, {
  required bool confirmed,
  bool blocking = false,
}) async {
  await lockTrustRemovalVotes(db, subject, object);
  await checkLockedTrustRemoval(
    db,
    subject,
    object,
    confirmed: confirmed,
    blocking: blocking,
  );
}

Future<void> lockTrustRemovalVotes(
  TenturaDb db,
  String subject,
  String object,
) => db.customStatement(
  r'''
SELECT FROM public.vote_user
WHERE subject = $1 OR object IN ($1, $2)
ORDER BY subject, object FOR UPDATE
''',
  [subject, object],
);

/// Read blocks in a *new statement* after waiting: a block can leave both
/// vote rows untouched. At REPEATABLE READ the shared generation update
/// (m0235, triggered by votes and blocks) forces stale writers to retry.
Future<void> checkLockedTrustRemoval(
  TenturaDb db,
  String subject,
  String object, {
  required bool confirmed,
  bool blocking = false,
}) async {
  final row = await db
      .customSelect(
        r'''
WITH votes AS MATERIALIZED (
  SELECT v.subject, v.object FROM public.vote_user v
  WHERE v.amount > 0 AND (v.subject = $1 OR v.object IN ($1, $2))
    AND NOT EXISTS (
      SELECT FROM public.user_block b
      WHERE (b.blocker_id, b.blocked_id) IN ((v.subject, v.object), (v.object, v.subject))
    )
)
SELECT EXISTS (SELECT FROM votes WHERE subject = $1 AND object = $2) AS removing,
       EXISTS (SELECT FROM votes WHERE subject = $2 AND object = $1)
       AND NOT EXISTS (
         SELECT FROM votes outgoing JOIN votes incoming
           ON incoming.subject = outgoing.object AND incoming.object = $1
         WHERE outgoing.subject = $1 AND outgoing.object <> $2
       ) AS last_tie,
       NOT EXISTS (SELECT FROM votes WHERE object = $2 AND subject <> $1) AS sole_support
''',
        variables: [Variable.withString(subject), Variable.withString(object)],
      )
      .getSingle();
  if (!row.read<bool>('removing')) return;
  if (row.read<bool>('last_tie')) {
    if (!blocking || !confirmed)
      throw TrustRemovalException.lastTie(blocking: blocking);
  } else if (row.read<bool>('sole_support') && !confirmed) {
    throw const TrustRemovalException.soleSupport();
  }
}
