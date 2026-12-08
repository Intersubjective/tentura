import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/port/agent_beacon_read_repository_port.dart';

import '../database/tentura_db.dart';

final class AgentBeaconReadRepository implements AgentBeaconReadRepositoryPort {
  const AgentBeaconReadRepository(this._db);

  final TenturaDb _db;

  static const _readableRequest = r'''
b.kind = 0 AND b.status NOT IN (2, 3) AND b.published_at IS NOT NULL
  AND public.beacon_can_read_content(b.id, $1)
''';

  @override
  Future<List<AgentBeaconListItem>> listRequests({
    required String viewerId,
    required String? after,
    required int limit,
  }) async {
    final rows = await _db
        .customSelect(
          r'''
WITH relations AS (
  SELECT id, 0 AS priority FROM public.beacon WHERE user_id = $1
  UNION ALL
  SELECT beacon_id, 1 FROM public.beacon_participant
  WHERE user_id = $1 AND room_access = $4
  UNION ALL
  SELECT beacon_id, 2 FROM public.beacon_forward_edge
  WHERE recipient_id = $1 AND cancelled_at IS NULL
), involved AS (
  SELECT id, min(priority) AS priority FROM relations GROUP BY id
)
SELECT b.id, b.title, b.user_id, u.display_name, involved.priority
FROM involved
JOIN public.beacon b ON b.id = involved.id
LEFT JOIN public."user" u ON u.id = b.user_id
'''
          'WHERE $_readableRequest'
          r'''
  AND ($2::text IS NULL OR b.id COLLATE "C" > $2)
ORDER BY b.id COLLATE "C"
LIMIT $3
''',
          variables: [
            Variable.withString(viewerId),
            Variable<String>(after),
            Variable.withInt(limit),
            Variable.withInt(RoomAccessBits.admitted),
          ],
        )
        .get();
    return [
      for (final row in rows)
        (
          id: row.read<String>('id'),
          title: row.read<String>('title'),
          authorId: row.readNullable<String>('user_id'),
          authorName: row.readNullable<String>('display_name'),
          relation: AgentBeaconRelation.values[row.read<int>('priority')],
        ),
    ];
  }

  @override
  Future<AgentBeaconSummary?> readRequest({
    required String beaconId,
    required String viewerId,
  }) async {
    final row = await _db
        .customSelect(
          '''
SELECT b.id, b.title, b.description, b.user_id, u.display_name
FROM public.beacon b
LEFT JOIN public."user" u ON u.id = b.user_id
WHERE b.id = \$2 AND $_readableRequest
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(beaconId),
          ],
        )
        .getSingleOrNull();
    if (row == null) return null;
    return (
      id: row.read<String>('id'),
      title: row.read<String>('title'),
      description: row.read<String>('description'),
      authorId: row.readNullable<String>('user_id'),
      authorName: row.readNullable<String>('display_name'),
    );
  }
}
