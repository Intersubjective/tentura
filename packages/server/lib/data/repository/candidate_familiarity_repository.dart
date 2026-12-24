import 'package:drift_postgres/drift_postgres.dart';

import 'package:tentura_server/domain/entity/help_offer_entity.dart';
import 'package:tentura_server/domain/port/candidate_familiarity_repository_port.dart';

import '../database/tentura_db.dart';
import 'help_offer_repository.dart' show decodeHelpOfferTypes;

final class CandidateFamiliarityRepository {
  const CandidateFamiliarityRepository(this._db);

  final TenturaDb _db;

  // The same evidence is available before a recipient has made an offer.
  static const _ties = r'''
       CASE WHEN outgoing.subject IS NOT NULL AND incoming.subject IS NOT NULL
            THEN greatest(outgoing.updated_at, incoming.updated_at)::text
       END AS mutual_since,
       ARRAY(
         SELECT m.phantom_id
         FROM public.phantom_merge m
         JOIN public.phantom p ON p.current_merge_id = m.id
         WHERE m.owner_id = $1 AND m.user_id = candidate.id AND m.undone_at IS NULL
         ORDER BY m.created_at, m.phantom_id
       ) AS merged_ids
''';
  static const _votes = r'''
LEFT JOIN public.vote_user outgoing
  ON outgoing.subject = $1 AND outgoing.object = candidate.id AND outgoing.amount > 0
LEFT JOIN public.vote_user incoming
  ON incoming.subject = candidate.id AND incoming.object = $1 AND incoming.amount > 0
''';

  Future<bool> allKnown(String owner, List<String> users) async {
    final rows = await _db
        .customSelect(
          '''
SELECT $_ties
FROM unnest(\$2::text[]) AS candidate(id)
$_votes
''',
          variables: [
            Variable.withString(owner),
            Variable<List<String>>(users, PgTypes.textArray),
          ],
        )
        .get();
    return rows.every(
      (row) => isKnownCandidate(
        merged: row.read<List<Object?>>('merged_ids').isNotEmpty,
        mutual: row.readNullable<String>('mutual_since') != null,
      ),
    );
  }

  Future<CandidateEvidence?> read({
    required String viewerId,
    required String beaconId,
    required String candidateId,
  }) async {
    final row = await _db
        .customSelect(
          '''
SELECT candidate.created_at::text AS account_created_at, candidate.display_name,
       offer.created_at::text AS offer_created_at,
       offer.message, offer.help_type, offer.offer_kind,
       outgoing.subject IS NOT NULL AS connects,
       $_ties,
       mutual.n AS mutual_count, mutual.ids AS mutual_ids,
       (SELECT count(*)::int FROM public.person_shared_contexts(\$1, \$3) s
        WHERE s.beacon_id <> \$2) AS shared_requests
FROM public.beacon b
JOIN public.beacon_help_offer offer ON offer.beacon_id = b.id AND offer.status = 0
JOIN public."user" candidate ON candidate.id = offer.user_id
$_votes
CROSS JOIN LATERAL (
  SELECT count(*)::int AS n,
         coalesce((array_agg(mine.object ORDER BY mine.object))[1:3],
                  '{}'::text[]) AS ids
  FROM public.vote_user mine
  JOIN public.vote_user theirs
    ON theirs.subject = \$3 AND theirs.object = mine.object AND theirs.amount > 0
  JOIN public.vote_user mine_reverse
    ON mine_reverse.subject = mine.object AND mine_reverse.object = \$1
      AND mine_reverse.amount > 0
  JOIN public.vote_user theirs_reverse
    ON theirs_reverse.subject = mine.object AND theirs_reverse.object = \$3
      AND theirs_reverse.amount > 0
  WHERE mine.subject = \$1 AND mine.amount > 0
    AND mine.object NOT IN (\$1, \$3)
    AND NOT public.block_hides(\$1, mine.object)
    AND NOT public.block_hides(\$3, mine.object)
) mutual
WHERE b.id = \$2 AND b.user_id = \$1 AND b.kind = 0
  AND candidate.id = \$3 AND candidate.id <> \$1
  AND public.beacon_can_read_content(b.id, \$1)
  AND NOT public.block_hides(\$1, \$3)
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(beaconId),
            Variable.withString(candidateId),
          ],
        )
        .getSingleOrNull();
    if (row == null) return null;
    final mutualSince = row.readNullable<String>('mutual_since');
    return (
      accountCreatedAt: DateTime.parse(row.read<String>('account_created_at')),
      displayName: row.read<String>('display_name'),
      offer: (
        createdAt: DateTime.parse(row.read<String>('offer_created_at')),
        message: row.read<String>('message'),
        helpTypes: decodeHelpOfferTypes(row.readNullable<String>('help_type')),
        isBackup: row.read<int>('offer_kind') == HelpOfferKind.backup,
      ),
      mergedPhantomIds: row.read<List<Object?>>('merged_ids').cast<String>(),
      connectsToCandidate: row.read<bool>('connects'),
      mutualSince: mutualSince == null ? null : DateTime.parse(mutualSince),
      mutualCount: row.read<int>('mutual_count'),
      mutualIds: row.read<List<Object?>>('mutual_ids').cast<String>(),
      sharedRequests: row.read<int>('shared_requests'),
    );
  }
}
