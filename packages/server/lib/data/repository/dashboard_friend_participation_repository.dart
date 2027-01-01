import 'package:injectable/injectable.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/entity/help_offer_admission_event.dart';
import 'package:tentura_server/domain/port/dashboard_friend_participation_port.dart';

import '../database/tentura_db.dart';
import 'constellation_field_repository.dart' show readCustomSelectTimestamptz;
import 'field_population_sql.dart';

@LazySingleton(as: DashboardFriendParticipationPort)
final class DashboardFriendParticipationRepository
    implements DashboardFriendParticipationPort {
  const DashboardFriendParticipationRepository(this._database);

  final TenturaDb _database;

  @override
  Future<List<DashboardFriendParticipation>> readFriends({
    required String viewerId,
    int? limit,
    DashboardFriendCursor? after,
  }) async {
    final rows = await _database
        .customSelect(
          '''
$_admissionsSql, ranked AS (
  SELECT *, count(*) OVER (PARTITION BY person_id) - 1 AS additional_count,
         row_number() OVER (PARTITION BY person_id ORDER BY accepted_at DESC, beacon_id) AS rn
  FROM admissions
), page AS (
  SELECT * FROM ranked WHERE rn = 1
    AND (\$5::timestamptz IS NULL OR accepted_at < \$5::timestamptz
         OR (accepted_at = \$5::timestamptz AND person_id > \$6))
  ORDER BY accepted_at DESC, person_id LIMIT \$4
)
SELECT p.*, u.display_name, u.image_id::text, $_requestColumns FROM page p
JOIN public."user" u ON u.id = p.person_id
$_requestJoins
ORDER BY p.accepted_at DESC, p.person_id
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(kConstellationContext),
            const Variable<String>(null),
            Variable<int>(limit),
            Variable<String>(after?.acceptedAt.toUtc().toIso8601String()),
            Variable<String>(after?.personId),
          ],
        )
        .get();
    return [
      for (final row in rows)
        (
          personId: row.read<String>('person_id'),
          displayName: row.read<String>('display_name'),
          avatarImageId: row.readNullable<String>('image_id'),
          representative: _admission(row),
          additionalCount: row.read<int>('additional_count'),
        ),
    ];
  }

  @override
  Future<DashboardParticipationPage> readRequests({
    required String viewerId,
    required String personId,
    required int limit,
    DashboardAdmissionCursor? cursor,
  }) async {
    if (limit < 1) throw RangeError.range(limit, 1, null, 'limit');
    final rows = await _database
        .customSelect(
          '$_admissionsSql'
          r'''
, page AS (SELECT beacon_id, accepted_at FROM admissions
WHERE $4::timestamptz IS NULL OR accepted_at < $4::timestamptz
   OR (accepted_at = $4::timestamptz AND beacon_id > $5)
ORDER BY accepted_at DESC, beacon_id LIMIT $6)
'''
          '''
SELECT p.*, $_requestColumns FROM page p
$_requestJoins ORDER BY p.accepted_at DESC, p.beacon_id
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(kConstellationContext),
            Variable.withString(personId),
            Variable<String>(cursor?.acceptedAt.toUtc().toIso8601String()),
            Variable<String>(cursor?.beaconId),
            Variable.withInt(limit + 1),
          ],
        )
        .get();
    final requests = rows.take(limit).map(_admission).toList(growable: false);
    return (
      requests: requests,
      nextCursor: rows.length > limit
          ? (
              acceptedAt: requests.last.acceptedAt,
              beaconId: requests.last.beaconId,
            )
          : null,
    );
  }

  static const _requestColumns =
      'b.title, b.user_id AS author_id, a.display_name AS author_name, a.image_id::text AS author_image_id';
  static const _requestJoins = '''
JOIN public.beacon b ON b.id = p.beacon_id
JOIN public."user" a ON a.id = b.user_id
''';

  static DashboardAdmission _admission(QueryRow row) => (
    beaconId: row.read<String>('beacon_id'),
    title: row.read<String>('title'),
    authorId: row.read<String>('author_id'),
    authorName: row.read<String>('author_name'),
    authorImageId: row.readNullable<String>('author_image_id'),
    acceptedAt:
        readCustomSelectTimestamptz(row.data['accepted_at']) ??
        (throw const FormatException('Missing admission time')),
  );

  // Set-wise equivalent of beacon_admitted_helper (m0210) and
  // user_hidden_for_viewer (m0193): anti-join both block directions instead
  // of evaluating block_hides for each pair. The batch content wall also
  // implements beacon_can_read_admitted_helpers. History
  // dates the pair but never grants access; legacy pairs predate the log.
  static final _admissionsSql =
      '''
WITH $fieldPopulationCtesSql, $fieldPinnedCteSql,
hidden AS MATERIALIZED (
  SELECT target_kind, target_id FROM public.field_hidden
  WHERE viewer_id = \$1 AND public.field_hide_is_effective(\$1, target_kind, target_id, hidden_at, expires_at)
), pairs AS MATERIALIZED (
  SELECT bp.user_id, bp.beacon_id, bp.created_at
  FROM public.beacon_participant bp
  JOIN population p ON p.id = bp.user_id
  JOIN public."user" u ON u.id = bp.user_id
  WHERE bp.room_access = 3 AND bp.role <> 6 AND bp.user_id <> \$1 AND (\$3::text IS NULL OR bp.user_id = \$3)
    AND NOT EXISTS (SELECT FROM public.user_block WHERE blocker_id = \$1 AND blocked_id = bp.user_id)
    AND NOT EXISTS (SELECT FROM public.user_block WHERE blocked_id = \$1 AND blocker_id = bp.user_id)
    AND u.display_name ~ '[^[:space:]]'
    AND NOT EXISTS (SELECT FROM hidden WHERE target_kind = 2 AND target_id = bp.user_id)
), candidates AS MATERIALIZED (
  SELECT b.id FROM public.beacon b
  JOIN (SELECT DISTINCT beacon_id FROM pairs) d ON b.id = d.beacon_id
  WHERE b.kind = 0 AND b.status IN (
      ${BeaconStatus.open.smallintValue}, ${BeaconStatus.needsMoreHelp.smallintValue}, ${BeaconStatus.enoughHelp.smallintValue}
    )
    AND b.published_at IS NOT NULL
    AND (b.user_id = \$1 OR $fieldRequestSourceSql)
    AND NOT EXISTS (SELECT FROM hidden WHERE target_kind = 0 AND target_id = b.id)
    AND NOT EXISTS (SELECT FROM hidden WHERE target_kind = 2 AND target_id = b.user_id)
    AND NOT EXISTS (SELECT FROM public.inbox_item WHERE user_id = \$1 AND beacon_id = b.id AND status = 2)
), readable AS MATERIALIZED (
  SELECT public.beacon_readable_ids(\$1, ARRAY(SELECT id FROM candidates)) AS id
), permitted AS MATERIALIZED (
  SELECT p.* FROM pairs p JOIN readable r ON r.id = p.beacon_id
  JOIN public.beacon b ON b.id = p.beacon_id AND b.user_id <> p.user_id
  WHERE NOT EXISTS (SELECT FROM public.user_block WHERE blocker_id = b.user_id AND blocked_id = p.user_id)
    AND NOT EXISTS (SELECT FROM public.user_block WHERE blocked_id = b.user_id AND blocker_id = p.user_id)
), latest AS (
  SELECT DISTINCT ON (e.beacon_id, e.offer_user_id) e.beacon_id, e.offer_user_id, e.created_at
  FROM public.beacon_help_offer_admission_event e
  JOIN permitted p ON p.beacon_id = e.beacon_id AND p.user_id = e.offer_user_id
  WHERE e.action IN (${HelpOfferAdmissionAction.autoAdmit.smallintValue}, ${HelpOfferAdmissionAction.accept.smallintValue})
  ORDER BY e.beacon_id, e.offer_user_id, e.seq DESC
), admissions AS (
  SELECT p.user_id AS person_id, p.beacon_id, coalesce(e.created_at, p.created_at) AS accepted_at
  FROM permitted p
  LEFT JOIN latest e ON e.beacon_id = p.beacon_id AND e.offer_user_id = p.user_id
)
''';
}
