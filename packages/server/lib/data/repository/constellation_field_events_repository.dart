import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/entity/gql_public/image_public_record.dart';
import 'package:tentura_server/domain/port/constellation_field_events_port.dart';

import '../database/tentura_db.dart';
import 'constellation_field_repository.dart';

@LazySingleton(as: ConstellationFieldEventsPort)
final class ConstellationFieldEventsRepository
    implements ConstellationFieldEventsPort {
  ConstellationFieldEventsRepository(this._database);

  final TenturaDb _database;

  // Access (including blocks) is decided once per Request, but the limit
  // counts transitions, including distinct re-entries on that Request.
  @override
  Future<ConstellationFieldEvents<ImagePublicRecord>> fetchFieldEvents({
    required String viewerId,
  }) async {
    final rows = await _database
        .customSelect(
          '''
WITH transitions AS (
  SELECT e.beacon_id, e.created_at, e.diff->>'toStatus' AS destination
  FROM public.beacon_activity_event e
  WHERE e.type = ${BeaconActivityEventTypeBits.beaconLifecycleChanged}
    AND e.visibility = ${BeaconActivityEventVisibilityBits.public}
    AND e.created_at >= now() - interval '${ConstellationFieldEventsPort.window.inHours} hours'
    AND e.diff->>'toStatus' IN ('${BeaconStatus.closed.smallintValue}', '${BeaconStatus.enoughHelp.smallintValue}')
    AND e.diff->>'fromStatus' IS DISTINCT FROM e.diff->>'toStatus'
), readable AS (
  SELECT public.beacon_readable_ids(\$1, ARRAY(
    SELECT b.id FROM public.beacon b
    WHERE b.id IN (SELECT beacon_id FROM transitions)
      AND b.kind = 0 AND b.user_id <> \$1 AND b.published_at IS NOT NULL
      AND public.field_item_visible(\$1, b.kind, b.id)
      AND (b.is_discoverable OR EXISTS (
        SELECT 1 FROM public.beacon_pinned pin
        WHERE pin.beacon_id = b.id AND pin.user_id = \$1
      ))
  )) AS id
)
SELECT t.beacon_id, t.created_at, t.destination, b.title, b.user_id,
       u.display_name, i.id::text AS avatar_id, i.hash AS avatar_hash,
       i.height AS avatar_height, i.width AS avatar_width,
       i.author_id AS avatar_author_id, i.created_at AS avatar_created_at
FROM transitions t
JOIN readable r ON r.id = t.beacon_id
JOIN public.beacon b ON b.id = t.beacon_id
JOIN public."user" u ON u.id = b.user_id
LEFT JOIN public.image i ON i.id = u.image_id
ORDER BY t.created_at DESC, t.beacon_id, t.destination
LIMIT ${kConstellationRequestCap + 1}
''',
          variables: [Variable.withString(viewerId)],
        )
        .get();
    return (
      capped: rows.length > kConstellationRequestCap,
      events: rows
          .take(kConstellationRequestCap)
          .map(_event)
          .toList(growable: false),
    );
  }

  static ConstellationFieldEvent<ImagePublicRecord> _event(QueryRow row) {
    final id = row.read<String>('beacon_id');
    final at =
        readCustomSelectTimestamptz(row.data['created_at']) ??
        (throw const FormatException('Missing transition time'));
    final type =
        row.read<String>('destination') ==
            '${BeaconStatus.closed.smallintValue}'
        ? ConstellationFieldEventType.closure
        : ConstellationFieldEventType.enoughHelp;
    return ConstellationFieldEvent(
      key: '$id:${type.name}:${at.microsecondsSinceEpoch}',
      type: type,
      beaconId: id,
      occurredAt: at,
      title: row.read<String>('title'),
      authorId: row.read<String>('user_id'),
      authorName: row.read<String>('display_name'),
      authorImage: readConstellationImage(row, 'avatar'),
    );
  }
}
