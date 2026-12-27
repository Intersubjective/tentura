import 'package:injectable/injectable.dart';
import 'package:postgres/postgres.dart' show Type, TypedValue;

import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/commitment/commitment_event_kind.dart';
import 'package:tentura_server/domain/coordination/coordination_response_type.dart';
import 'package:tentura_server/domain/entity/constellation_activity.dart';
import 'package:tentura_server/domain/entity/help_offer_admission_event.dart';
import 'package:tentura_server/domain/port/constellation_activity_port.dart';

import '../database/sql/request_unread_sql.dart' show personWrittenMessageSql;
import '../database/tentura_db.dart';
import 'field_activity_eligibility_sql.dart';
import 'forward_full_chain_sql.dart';
import 'room_access_sql.dart';

// The sources of activity, joined in `facts`. Each one selects `access,
// beacon_id, person_id, created_at` for the ids in `eligible`, since
// `bounds.started`. `access` names the rule beyond content access that
// `allowed` applies to its rows.

const _beaconEventsSql =
    '''
SELECT 'content' AS access, e.beacon_id, e.actor_id AS person_id, e.created_at
FROM public.beacon_activity_event e
WHERE e.beacon_id = ANY(ARRAY(SELECT id FROM eligible))
  AND e.created_at >= (SELECT started FROM bounds)
  AND e.type IN (
    ${BeaconActivityEventTypeBits.beaconPublished},
    ${BeaconActivityEventTypeBits.beaconLifecycleChanged}
  )
  AND e.visibility = ${BeaconActivityEventVisibilityBits.public}
  AND e.actor_id IS NOT NULL
''';

/// The latest decision about each helper is found first and tested after, so
/// that a later decline or removal cancels an admission.
final _admissionsSql =
    '''
SELECT 'involvement', latest.beacon_id, latest.offer_user_id, latest.created_at
FROM (
  SELECT DISTINCT ON (a.beacon_id, a.offer_user_id)
         a.beacon_id, a.offer_user_id, a.action, a.created_at
  FROM public.beacon_help_offer_admission_event a
  WHERE a.beacon_id = ANY(ARRAY(SELECT id FROM eligible))
  ORDER BY a.beacon_id, a.offer_user_id, a.seq DESC
) latest
JOIN public.beacon_participant bp
  ON bp.beacon_id = latest.beacon_id
  AND bp.user_id = latest.offer_user_id
  AND bp.room_access = ${RoomAccessBits.admitted}
WHERE latest.created_at >= (SELECT started FROM bounds)
  AND latest.action IN (
    ${HelpOfferAdmissionAction.autoAdmit.smallintValue},
    ${HelpOfferAdmissionAction.accept.smallintValue}
  )
''';

/// Offers that are active now, each at the time it was made. An edit or a
/// readmission writes no `offered` event, so neither moves the offer.
final _helpOffersSql =
    '''
SELECT 'full_chain', latest.beacon_id, latest.user_id, latest.created_at
FROM (
  SELECT DISTINCT ON (c.beacon_id, c.user_id)
         c.beacon_id, c.user_id, c.created_at
  FROM public.beacon_commitment_event c
  WHERE c.beacon_id = ANY(ARRAY(SELECT id FROM eligible))
    AND c.kind = ${CommitmentEventKind.offered.smallintValue}
  ORDER BY c.beacon_id, c.user_id, c.seq DESC
) latest
JOIN public.beacon_help_offer ho
  ON ho.beacon_id = latest.beacon_id
  AND ho.user_id = latest.user_id
  AND ho.status = 0
WHERE latest.created_at >= (SELECT started FROM bounds)
  AND NOT EXISTS (
    SELECT 1 FROM public.beacon_help_offer_coordination hoc
    WHERE hoc.offer_beacon_id = latest.beacon_id
      AND hoc.offer_user_id = latest.user_id
      AND hoc.response_type = ${CoordinationResponseType.notSuitable.smallintValue}
  )
''';

/// A forward that its recipient rejected stays: its absence would tell.
const _forwardsSql = '''
SELECT 'full_chain', fe.beacon_id, fe.sender_id, fe.created_at
FROM public.beacon_forward_edge fe
WHERE fe.beacon_id = ANY(ARRAY(SELECT id FROM eligible))
  AND fe.created_at >= (SELECT started FROM bounds)
  AND fe.cancelled_at IS NULL
''';

/// Whether message `m` is an authored one of the General discussion.
final _generalMessageSql =
    '''
m.thread_item_id IS NULL
AND m.author_id IS NOT NULL
AND $personWrittenMessageSql
''';

final _messagesSql =
    '''
SELECT 'room', m.beacon_id, m.author_id, m.created_at
FROM public.beacon_room_message m
WHERE m.beacon_id = ANY(ARRAY(SELECT id FROM eligible))
  AND m.created_at >= (SELECT started FROM bounds)
  AND $_generalMessageSql
''';

/// A reaction counts by its own time, however old its message is. The author of
/// the message needs no visibility, but a block between them and the viewer
/// hides the message and so the reaction.
final _reactionsSql =
    '''
SELECT 'room', m.beacon_id, r.user_id, r.created_at
FROM public.beacon_room_message_reaction r
JOIN public.beacon_room_message m ON m.id = r.message_id
WHERE m.beacon_id = ANY(ARRAY(SELECT id FROM eligible))
  AND r.created_at >= (SELECT started FROM bounds)
  AND $_generalMessageSql
  AND NOT EXISTS (SELECT 1 FROM blocked WHERE blocked.id = m.author_id)
''';

/// The read for viewer `$1`, ids `$2` and trust context `$3`, in slots of `$4`
/// seconds that began in the last `$5` seconds.
///
/// Events are reduced to distinct facts before any access or visibility
/// function runs, so these run per object with facts and not per event. The
/// ids they are asked about are materialized: Postgres would otherwise move the
/// call below the DISTINCT.
final _activitySql =
    '''
WITH bounds AS MATERIALIZED (
  -- The first slot that began no earlier than the span ago.
  SELECT date_bin(
    make_interval(secs => \$4),
    now() - make_interval(secs => \$5) - interval '1 microsecond',
    'epoch'::timestamptz
  ) + make_interval(secs => \$4) AS started
),
eligible AS MATERIALIZED (
  SELECT b.id FROM public.beacon b
  WHERE b.id = ANY(\$2::text[]) AND $fieldActivityEligibleSql
),
blocked AS MATERIALIZED (
  SELECT ub.blocked_id AS id FROM public.user_block ub
  WHERE ub.blocker_id = \$1
  UNION
  SELECT ub.blocker_id FROM public.user_block ub WHERE ub.blocked_id = \$1
),
facts AS MATERIALIZED (
  SELECT DISTINCT access, beacon_id, person_id,
         date_bin(
           make_interval(secs => \$4), created_at, 'epoch'::timestamptz
         ) AS slot
  FROM (
$_beaconEventsSql
UNION ALL
$_admissionsSql
UNION ALL
$_helpOffersSql
UNION ALL
$_forwardsSql
UNION ALL
$_messagesSql
UNION ALL
$_reactionsSql
  ) events
),
readable AS MATERIALIZED (
  SELECT r.id
  FROM public.beacon_readable_ids(
    \$1, ARRAY(SELECT DISTINCT beacon_id FROM facts)
  ) AS r(id)
  WHERE EXISTS (SELECT 1 FROM facts)
),
involvement_asked AS MATERIALIZED (
  SELECT DISTINCT f.beacon_id
  FROM facts f JOIN readable r ON r.id = f.beacon_id
  WHERE f.access = 'involvement'
),
involved AS MATERIALIZED (
  SELECT a.beacon_id FROM involvement_asked a
  WHERE public.beacon_can_read_involvement(a.beacon_id, \$1)
),
full_chain_asked AS MATERIALIZED (
  SELECT DISTINCT f.beacon_id
  FROM facts f JOIN readable r ON r.id = f.beacon_id
  WHERE f.access = 'full_chain'
),
full_chain AS MATERIALIZED (
  SELECT b.id AS beacon_id
  FROM full_chain_asked a JOIN public.beacon b ON b.id = a.beacon_id
  WHERE $viewerSeesFullChainSql
),
room_asked AS MATERIALIZED (
  SELECT DISTINCT f.beacon_id
  FROM facts f JOIN readable r ON r.id = f.beacon_id
  WHERE f.access = 'room'
),
in_room AS MATERIALIZED (
  SELECT b.id AS beacon_id
  FROM room_asked a JOIN public.beacon b ON b.id = a.beacon_id
  WHERE $viewerCanUseRoomSql
),
allowed AS MATERIALIZED (
  SELECT f.person_id, f.beacon_id, f.slot
  FROM facts f JOIN readable r ON r.id = f.beacon_id
  WHERE CASE f.access
    WHEN 'content' THEN true
    WHEN 'involvement' THEN f.beacon_id IN (SELECT beacon_id FROM involved)
    WHEN 'full_chain' THEN f.beacon_id IN (SELECT beacon_id FROM full_chain)
    WHEN 'room' THEN f.beacon_id IN (SELECT beacon_id FROM in_room)
    ELSE false
  END
),
visible AS MATERIALIZED (
  SELECT unnest(public.person_visible_peer_ids_tx(\$1, \$3)) AS id
  WHERE EXISTS (SELECT 1 FROM allowed)
  UNION
  SELECT \$1
),
actors AS MATERIALIZED (
  SELECT v.id FROM visible v
  WHERE NOT EXISTS (SELECT 1 FROM blocked WHERE blocked.id = v.id)
)
SELECT DISTINCT a.person_id, a.beacon_id,
       extract(epoch FROM a.slot)::bigint AS slot_seconds
FROM allowed a JOIN actors ON actors.id = a.person_id
ORDER BY slot_seconds DESC
LIMIT $kConstellationActivityEventCap
''';

@LazySingleton(
  as: ConstellationActivityPort,
  env: [Environment.dev, Environment.prod],
)
final class ConstellationActivityRepository
    implements ConstellationActivityPort {
  ConstellationActivityRepository(this._database);

  final TenturaDb _database;

  @override
  Future<List<ConstellationActivityEvent>> activityOn({
    required String viewerId,
    required String context,
    required Set<String> beaconIds,
    required ConstellationActivityWindow window,
  }) async {
    if (beaconIds.isEmpty) return const [];
    final rows = await _database
        .customSelect(
          _activitySql,
          variables: [
            Variable.withString(viewerId),
            Variable(TypedValue(Type.textArray, beaconIds.toList())),
            Variable.withString(context),
            Variable.withInt(window.slot.inSeconds),
            Variable.withInt(window.span.inSeconds),
          ],
        )
        .get();
    return [
      for (final row in rows)
        ConstellationActivityEvent(
          personId: row.read<String>('person_id'),
          beaconId: row.read<String>('beacon_id'),
          slot: DateTime.fromMillisecondsSinceEpoch(
            row.read<int>('slot_seconds') * Duration.millisecondsPerSecond,
            isUtc: true,
          ),
        ),
    ];
  }
}
