import 'package:tentura_server/consts/beacon_room_consts.dart';

/// Whether the viewer `$1` may use the room of Request or Post `b`. Never
/// wider than `RoomAccessPolicy.canUseRoom`: `beacon_effective_admission`
/// hides blocked pairs but also accepts a participant with `role = 1` alone,
/// so the policy's own grounds are required too.
const viewerCanUseRoomSql =
    '''
(
  public.beacon_effective_admission(b.id, \$1)
  AND (
    b.user_id = \$1
    OR EXISTS (
      SELECT 1 FROM public.beacon_steward bs
      WHERE bs.beacon_id = b.id AND bs.user_id = \$1
    )
    OR EXISTS (
      SELECT 1 FROM public.beacon_participant bp
      WHERE bp.beacon_id = b.id AND bp.user_id = \$1
        AND bp.room_access = ${RoomAccessBits.admitted}
    )
  )
)''';
