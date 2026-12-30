import 'package:injectable/injectable.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/entity/help_offer_admission_event.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/dashboard_friend_participation_port.dart';
import 'package:tentura_server/domain/request_context.dart';

import '../database/tentura_db.dart';
import 'constellation_field_repository.dart' show readCustomSelectTimestamptz;
import 'field_population_sql.dart';

@LazySingleton(as: DashboardFriendParticipationPort)
final class DashboardFriendParticipationRepository
    implements DashboardFriendParticipationPort {
  const DashboardFriendParticipationRepository(this._database);

  final TenturaDb _database;

  String get _viewer =>
      RequestContext.current?.actor ?? (throw const UnauthorizedException());

  @override
  Future<List<DashboardFriendParticipation>> readFriends() async {
    final rows = await _database
        .customSelect(
          '''
$_admissionsSql, ranked AS (
  SELECT *, count(*) OVER (PARTITION BY person_id) - 1 AS additional_count,
         row_number() OVER (PARTITION BY person_id ORDER BY accepted_at DESC, beacon_id) AS rn
  FROM admissions
)
SELECT * FROM ranked WHERE rn = 1 ORDER BY accepted_at DESC, person_id
''',
          variables: [
            Variable.withString(_viewer),
            Variable.withString(kConstellationContext),
            const Variable<String>(null),
          ],
        )
        .get();
    return [
      for (final row in rows)
        (
          personId: row.read<String>('person_id'),
          representative: _admission(row),
          additionalCount: row.read<int>('additional_count'),
        ),
    ];
  }

  @override
  Future<DashboardParticipationPage> readRequests({
    required String personId,
    required int limit,
    DashboardAdmission? cursor,
  }) async {
    if (limit < 1) throw RangeError.range(limit, 1, null, 'limit');
    final rows = await _database
        .customSelect(
          '$_admissionsSql'
          r'''
SELECT beacon_id, accepted_at FROM admissions
WHERE $4::timestamptz IS NULL OR accepted_at < $4::timestamptz
   OR (accepted_at = $4::timestamptz AND beacon_id > $5)
ORDER BY accepted_at DESC, beacon_id LIMIT $6
''',
          variables: [
            Variable.withString(_viewer),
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
      nextCursor: rows.length > limit ? requests.last : null,
    );
  }

  static DashboardAdmission _admission(QueryRow row) => (
    beaconId: row.read<String>('beacon_id'),
    acceptedAt:
        readCustomSelectTimestamptz(row.data['accepted_at']) ??
        (throw const FormatException('Missing admission time')),
  );

  // The view supplies one current pair, excluding authors and author-helper
  // blocks. Check content access once per distinct candidate Request. History
  // dates the pair but never grants access; legacy pairs predate the log.
  static final _admissionsSql =
      '''
WITH $fieldPopulationCtesSql, $fieldPinnedCteSql,
helpers AS MATERIALIZED (
  SELECT h.beacon_id, h.user_id
  FROM public.beacon_admitted_helper h
  JOIN population p ON p.id = h.user_id
  JOIN public."user" u ON u.id = h.user_id
  WHERE h.user_id <> \$1 AND (\$3::text IS NULL OR h.user_id = \$3)
    AND u.display_name ~ '[^[:space:]]'
    AND NOT public.user_hidden_for_viewer(u, json_build_object('x-hasura-user-id', \$1::text))
    AND public.field_item_visible(\$1, 2, h.user_id)
), readable AS MATERIALIZED (
  SELECT b.id FROM public.beacon b
  WHERE b.id IN (SELECT beacon_id FROM helpers)
    AND b.kind = 0 AND b.status IN (
      ${BeaconStatus.open.smallintValue}, ${BeaconStatus.needsMoreHelp.smallintValue}, ${BeaconStatus.enoughHelp.smallintValue}
    )
    AND b.published_at IS NOT NULL
    AND (b.user_id = \$1 OR $fieldRequestSourceSql)
    AND public.field_item_visible(\$1, b.kind, b.id)
    AND public.field_item_visible(\$1, 2, b.user_id)
    AND public.beacon_can_read_admitted_helpers(b.id, \$1)
), admissions AS MATERIALIZED (
  SELECT h.user_id AS person_id, h.beacon_id, coalesce((
    SELECT e.created_at FROM public.beacon_help_offer_admission_event e
    WHERE e.beacon_id = h.beacon_id AND e.offer_user_id = h.user_id
      AND e.action IN (${HelpOfferAdmissionAction.autoAdmit.smallintValue}, ${HelpOfferAdmissionAction.accept.smallintValue})
    ORDER BY e.seq DESC LIMIT 1
  ), bp.created_at) AS accepted_at
  FROM helpers h
  JOIN readable r ON r.id = h.beacon_id
  JOIN public.beacon_participant bp USING (beacon_id, user_id)
)
''';
}
