import 'package:drift_postgres/drift_postgres.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';

import '../database/tentura_db.dart';

/// The same predicates apply to a subscription's candidates and to the
/// (viewer_id, peer_id) pairs in a worker's delivery batch, aliased as w.
enum PresenceSocialGrant {
  friendship('public.user_is_mutual_friend(w.viewer_id, w.peer_id)'),
  sharedRoom('''
EXISTS (
  SELECT 1 FROM public.beacon_participant a
  JOIN public.beacon_participant b USING (beacon_id)
  WHERE a.user_id = w.viewer_id AND b.user_id = w.peer_id
    AND a.room_access = ${RoomAccessBits.admitted}
    AND b.room_access = ${RoomAccessBits.admitted}
)
''');

  const PresenceSocialGrant(this._sql);
  final String _sql;

  static final anySql = values.map((grant) => grant._sql).join(' OR ');

  Future<Set<String>> matchingPeers(
    TenturaDb database,
    String viewerId,
    Iterable<String> peerIds,
  ) async {
    final candidates = peerIds
        .where((id) => id.isNotEmpty && id != viewerId)
        .toList();
    if (viewerId.isEmpty || candidates.isEmpty) return {};
    final rows = await database
        .customSelect(
          '''
SELECT w.peer_id
FROM (SELECT \$1::text AS viewer_id, unnest(\$2::text[]) AS peer_id) w
WHERE $_sql
''',
          variables: [
            Variable.withString(viewerId),
            Variable<List<String>>(candidates, PgTypes.textArray),
          ],
        )
        .get();
    return {for (final row in rows) row.read<String>('peer_id')};
  }
}
