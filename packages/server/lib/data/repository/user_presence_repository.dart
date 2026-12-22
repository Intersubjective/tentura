import 'package:injectable/injectable.dart';
import 'package:drift_postgres/drift_postgres.dart';

import 'package:tentura_root/domain/enums.dart';

import 'package:tentura_server/domain/entity/user_presence_entity.dart';
import 'package:tentura_server/domain/port/user_presence_repository_port.dart';

import '../database/tentura_db.dart';
import '../mapper/user_presence_mapper.dart';
import 'field_population_sql.dart';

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
    if (requested.isEmpty) return const {};
    // Use Field's content grants, not its wider population (one-way trust).
    // user_presence_hidden_for_viewer delegates to block_hides. Apply it to
    // the user ID so even a peer with no presence row cannot bypass a block.
    final rows = await _database
        .customSelect(
          '''
WITH $fieldPopulationCtesSql
SELECT u.id FROM public."user" u
WHERE u.id = ANY(\$3::text[])
  AND NOT public.block_hides(\$1, u.id)
  AND (u.id = ANY(\$4::text[]) OR u.id IN (
    SELECT id FROM visible UNION SELECT id FROM bond UNION SELECT id FROM temporary
  ))
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(''),
            Variable<List<String>>(requested.toList(), PgTypes.textArray),
            Variable<List<String>>(
              friendsAndParticipants.toList(),
              PgTypes.textArray,
            ),
          ],
        )
        .get();
    return {for (final row in rows) row.read<String>('id')};
  }

  @override
  Future<Set<(String, String)>> hiddenWatches(
    Set<(String, String)> watches,
  ) async {
    if (watches.isEmpty) return const {};
    final rows = await _database
        .customSelect(
          r'''
SELECT w.viewer_id, w.peer_id
FROM unnest($1::text[], $2::text[]) AS w(viewer_id, peer_id)
WHERE public.block_hides(w.viewer_id, w.peer_id)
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
