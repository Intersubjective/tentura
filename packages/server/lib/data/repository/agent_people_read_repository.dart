import 'dart:convert';

import 'package:drift_postgres/drift_postgres.dart';

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/entity/invitation_entity.dart';
import 'package:tentura_server/domain/entity/person_tag.dart';

import '../database/tentura_db.dart';
import 'field_population_sql.dart';

/// Account-local reads used in the MCP overview and person dossier.
final class AgentPeopleReadRepository {
  const AgentPeopleReadRepository(this._db);

  final TenturaDb _db;

  /// Use the owner's last delete result, never a caller-supplied snapshot.
  Future<PersonTagSnapshot?> deletedTag(String ownerId, String tagId) async {
    final row = await _db
        .customSelect(
          r'''
SELECT result::text AS snapshot FROM public.person_tag_op_log
WHERE owner_id = $1 AND result->'tag'->>'id' = $2
ORDER BY created_at DESC, client_op_id DESC LIMIT 1
''',
          variables: [Variable.withString(ownerId), Variable.withString(tagId)],
        )
        .getSingleOrNull();
    return row == null
        ? null
        : PersonTagSnapshot.fromJson(
            jsonDecode(row.read<String>('snapshot')),
            stored: true,
          );
  }

  /// Replay only the original issuer's creation, never a new invitation
  /// to someone with the same addressee name.
  Future<String?> invitationByDigest(String ownerId, String digest) async {
    final row = await _db
        .customSelect(
          r'''
SELECT id FROM public.invitation
WHERE user_id = $1 AND phantom_id IS NULL AND beacon_id IS NULL
  AND encode(sha256(convert_to(user_id || ':' || id, 'UTF8')), 'hex') = $2
''',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(digest),
          ],
        )
        .getSingleOrNull();
    return row?.read<String>('id');
  }

  /// The app's mutualFriends projection, without loading profiles or scores
  /// for each match. Order by ID rather than exposing the ranking order.
  Future<List<String>> mutualFriendIds(String viewer, String person) async {
    final rows = await _db
        .customSelect(
          r'SELECT id FROM public.mutual_friends($1, $2, $3) ORDER BY id',
          variables: [
            Variable.withString(viewer),
            Variable.withString(person),
            Variable.withString(kConstellationContext),
          ],
        )
        .get();
    return [for (final row in rows) row.read<String>('id')];
  }

  /// Live, unblocked genealogy nodes only. Count after filtering, in the same
  /// snapshot as the page. History uses edge time, not account creation time.
  Future<InviteePage> invitees(
    String viewer,
    String inviter, {
    required int limit,
    required int offset,
    ({DateTime from, DateTime to})? window,
  }) async {
    final rows = await _db
        .customSelect(
          '''
SELECT descendant_user_id AS id, created_at::text AS joined,
       count(*) OVER () AS total
FROM public.invite_genealogy
WHERE ancestor_user_id = \$1 AND descendant_user_id IS NOT NULL
  AND NOT public.block_hides(\$2, descendant_user_id)
${window == null ? 'ORDER BY descendant_user_created_at, descendant_node_key' : r'''
  AND created_at >= $5::text::timestamptz AND created_at < $6::text::timestamptz
ORDER BY created_at DESC, descendant_node_key'''}
LIMIT \$3 OFFSET \$4
''',
          variables: [
            Variable.withString(inviter),
            Variable.withString(viewer),
            Variable.withInt(limit),
            Variable.withInt(offset),
            if (window != null) ...[
              Variable.withString(window.from.toIso8601String()),
              Variable.withString(window.to.toIso8601String()),
            ],
          ],
        )
        .get();
    return (
      total: rows.isEmpty ? 0 : rows.first.read<int>('total'),
      items: [
        for (final row in rows)
          (
            id: row.read<String>('id'),
            at: DateTime.parse(row.read<String>('joined')).toUtc(),
          ),
      ],
    );
  }

  Future<List<OwnerInvitation>> invitations(
    String ownerId,
    DateTime cutoff, {
    required int limit,
    String? id,
    String? after,
  }) async {
    final query = _db.select(_db.invitations)
      ..where((t) => t.userId.equals(ownerId));
    if (id != null) {
      query.where((t) => t.id.equals(id) & t.invitedId.isNull());
    } else {
      query.where(
        (t) =>
            t.invitedId.isNotNull() |
            t.phantomId.isNotNull() |
            t.createdAt.isBiggerOrEqualValue(PgDateTime(cutoff)),
      );
    }
    if (after != null) query.where((t) => t.id.isBiggerThanValue(after));
    query
      ..orderBy([(t) => OrderingTerm.asc(t.id)])
      ..limit(limit);
    return query
        .map(
          (row) => (
            id: row.id,
            name: row.addresseeName,
            created: row.createdAt.dateTime.toUtc(),
            phantomId: row.phantomId,
            invitedId: row.invitedId,
            acceptedAt: row.acceptedAt?.dateTime.toUtc(),
          ),
        )
        .get();
  }

  Future<int> contactChecksToday(String ownerId) async {
    final row = await _db
        .customSelect(
          r'''
SELECT count FROM public.contact_check_usage
WHERE user_id = $1 AND day = public.utc_today()
''',
          variables: [Variable.withString(ownerId)],
        )
        .getSingleOrNull();
    return row?.read<int>('count') ?? 0;
  }

  /// Real accounts only, before the Post forward gate. Use the uncapped
  /// Field population so the picker also works on explicit ties without MR.
  Future<Map<String, String>> postCandidates(String ownerId) async {
    final rows = await _db
        .customSelect(
          '''
WITH $fieldPopulationCtesSql
SELECT u.id, u.display_name FROM population p JOIN public."user" u ON u.id = p.id
WHERE u.id <> \$1 AND NOT public.block_hides(\$1, u.id)
''',
          variables: [Variable.withString(ownerId), Variable.withString('')],
        )
        .get();
    return {
      for (final row in rows)
        row.read<String>('id'): row.read<String>('display_name'),
    };
  }

  /// Use the same uncapped people population and block filter as Field search.
  Future<bool> isVisible(String ownerId, String personId) async {
    final row = await _db
        .customSelect(
          '''
WITH $fieldPopulationCtesSql
SELECT EXISTS (
  SELECT 1 FROM population p JOIN public."user" u ON u.id = p.id
  WHERE u.id = \$3 AND NOT public.block_hides(\$1, u.id)
) AS visible
''',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(kConstellationContext),
            Variable.withString(personId),
          ],
        )
        .getSingle();
    return row.read<bool>('visible');
  }

  Future<
    Map<String, ({int vote, bool trustsViewer, bool mutual, String createdAt})>
  >
  profiles(
    String ownerId,
    List<String> personIds,
  ) async {
    if (personIds.isEmpty) return const {};
    final rows = await _db
        .customSelect(
          r'''
SELECT u.id, u.created_at::text AS created_at,
       public.user_get_my_vote(u, viewer.session) AS vote,
       public.user_get_trusts_viewer(u, viewer.session) AS trusts_viewer,
       public.user_get_is_mutual_friend(u, viewer.session) AS mutual
FROM public."user" u
CROSS JOIN (SELECT json_build_object('x-hasura-user-id', $1::text) AS session) viewer
WHERE u.id = ANY($2::text[]) AND NOT public.block_hides($1, u.id)
''',
          variables: [
            Variable.withString(ownerId),
            Variable<List<String>>(personIds, PgTypes.textArray),
          ],
        )
        .get();
    return {
      for (final row in rows)
        row.read<String>('id'): (
          vote: row.read<int>('vote'),
          trustsViewer: row.read<bool>('trusts_viewer'),
          mutual: row.read<bool>('mutual'),
          createdAt: DateTime.parse(
            row.read<String>('created_at'),
          ).toUtc().toIso8601String(),
        ),
    };
  }
}
