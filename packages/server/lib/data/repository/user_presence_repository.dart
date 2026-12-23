import 'package:injectable/injectable.dart';
import 'package:drift_postgres/drift_postgres.dart';

import 'package:tentura_root/domain/enums.dart';

import 'package:tentura_server/domain/entity/user_presence_entity.dart';
import 'package:tentura_server/domain/port/user_presence_repository_port.dart';

import '../database/tentura_db.dart';
import '../mapper/user_presence_mapper.dart';
import 'presence_social_grant.dart';

@Injectable(
  as: UserPresenceRepositoryPort,
  env: [
    Environment.dev,
    Environment.prod,
  ],
  order: 1,
)
class UserPresenceRepository implements UserPresenceBatchPort {
  const UserPresenceRepository(this._database);

  final TenturaDb _database;

  @override
  Future<UserPresenceEntity?> get(String userId) async =>
      (await getMany([userId]))[userId];

  @override
  Future<Set<String>> watchablePeerIds({
    required String viewerId,
    required Set<String> requested,
    required Set<String> friendsAndParticipants,
  }) async {
    final allowed = await _watchablePairs(
      {for (final peerId in requested) (viewerId, peerId)},
      friendsAndParticipants: friendsAndParticipants,
    );
    return {for (final (_, peerId) in allowed) peerId};
  }

  @override
  Future<Set<(String, String)>> hiddenWatches(
    Set<(String, String)> watches,
  ) async => watches.difference(await _watchablePairs(watches));

  /// Subscriptions already have the social grants for their single viewer.
  /// For delivery, evaluate those same predicates for all pairs in the query.
  /// Group by viewer so each Field lookup runs at most once per viewer, not
  /// once per watched peer. One-way trust alone is not a content grant.
  Future<Set<(String, String)>> _watchablePairs(
    Set<(String, String)> watches, {
    Set<String>? friendsAndParticipants,
  }) async {
    if (watches.isEmpty) return const {};
    final social = friendsAndParticipants == null
        ? PresenceSocialGrant.anySql
        : r'w.peer_id = ANY($3::text[])';
    final rows = await _database
        .customSelect(
          '''
WITH watches AS MATERIALIZED (
  SELECT * FROM unnest(\$1::text[], \$2::text[]) AS pairs(viewer_id, peer_id)
), field AS MATERIALIZED (
  SELECT v.viewer_id, f.peer_id
  FROM (SELECT DISTINCT viewer_id FROM watches) v
  CROSS JOIN LATERAL (
    SELECT unnest(public.person_visible_peer_ids_tx(v.viewer_id, '')) AS peer_id
    UNION ALL SELECT peer_id FROM public.person_bond_peers(v.viewer_id)
    UNION ALL SELECT peer_id FROM public.person_temporary_forward_peers(v.viewer_id)
  ) f
)
SELECT w.viewer_id, w.peer_id
FROM watches w JOIN public."user" u ON u.id = w.peer_id
WHERE w.viewer_id <> w.peer_id AND NOT public.block_hides(w.viewer_id, w.peer_id)
  AND ($social OR (w.viewer_id, w.peer_id) IN (SELECT viewer_id, peer_id FROM field))
''',
          variables: [
            Variable<List<String>>(
              [for (final (viewer, _) in watches) viewer],
              PgTypes.textArray,
            ),
            Variable<List<String>>(
              [for (final (_, peer) in watches) peer],
              PgTypes.textArray,
            ),
            if (friendsAndParticipants != null)
              Variable<List<String>>(
                friendsAndParticipants.toList(),
                PgTypes.textArray,
              ),
          ],
        )
        .get();
    return {
      for (final row in rows)
        (row.read<String>('viewer_id'), row.read<String>('peer_id')),
    };
  }

  @override
  Future<Map<String, UserPresenceEntity>> getMany(List<String> userIds) async {
    if (userIds.isEmpty) return const {};
    final table = _database.userPresence;
    final rows = await _database
        .customSelect(
          r'SELECT * FROM public.user_presence WHERE user_id = ANY($1::text[])',
          variables: [Variable<List<String>>(userIds, PgTypes.textArray)],
          readsFrom: {table},
        )
        .get();
    return {
      for (final row in rows)
        row.read<String>('user_id'): userPresenceModelToEntity(
          table.map(row.data),
        ),
    };
  }

  @override
  Future<void> update(
    String userId, {
    DateTime? lastSeenAt,
    DateTime? lastNotifiedAt,
    UserPresenceStatus? status,
  }) => _database.managers.userPresence
      .filter((t) => t.userId.id(userId))
      .update(
        (o) => o(
          userId: Value(userId),
          status: Value.absentIfNull(status),
          lastSeenAt: Value.absentIfNull(
            lastSeenAt == null ? null : PgDateTime(lastSeenAt),
          ),
          lastNotifiedAt: Value.absentIfNull(
            lastNotifiedAt == null ? null : PgDateTime(lastNotifiedAt),
          ),
        ),
      );
}
