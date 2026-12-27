import 'package:tentura_server/consts/beacon_room_consts.dart';

import 'room_unread_sql.dart';

/// Whether Post `b` is on the map of the viewer `$1`: they wrote it or are an
/// admitted addressee, and it is open and unexpired, or they pinned or placed
/// it. A pin or a place never replaces the membership.
const fieldPostOnMapSql =
    '''
(
  b.status IN (0, 6)
  -- The viewer's own Posts, as an array: it is compared before the costly
  -- checks around it run, whatever the plan.
  AND b.id = ANY(ARRAY(
    SELECT own.id FROM public.beacon own
    WHERE own.user_id = \$1 AND own.kind = 1
    UNION
    SELECT bp.beacon_id FROM public.beacon_participant bp
    WHERE bp.user_id = \$1
      AND bp.role = ${BeaconParticipantRoleBits.addressee}
      AND bp.room_access = ${RoomAccessBits.admitted}
  ))
  AND (
    (b.status = 0 AND b.expires_at > now())
    OR EXISTS (
      SELECT 1 FROM public.constellation_anchor placed
      WHERE placed.viewer_id = \$1 AND placed.beacon_id = b.id
        AND placed.tombstone_at IS NULL
    )
    OR EXISTS (
      SELECT 1 FROM public.beacon_pinned pin
      WHERE pin.beacon_id = b.id AND pin.user_id = \$1
    )
  )
)''';

/// Whether Request or Post `b` may show activity to the viewer `$1`:
/// published, not deleted, not hidden or rejected, not muted and, for a Post,
/// on their map. It does not decide access: the caller must also ask
/// `beacon_readable_ids`, which checks content access and blocks.
const fieldActivityEligibleSql =
    '''
(
  b.published_at IS NOT NULL
  AND b.status NOT IN (2, 3)
  AND public.field_item_visible(\$1, b.kind, b.id)
  AND NOT $fieldViewerMutedSql
  AND (b.kind = 0 OR $fieldPostOnMapSql)
)''';
