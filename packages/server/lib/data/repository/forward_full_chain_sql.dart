import 'package:tentura_server/consts/beacon_room_consts.dart';

/// Whether the viewer `$1` may see every live forward of Request or Post `b`:
/// they may read its involvement and are its author, an end of a live forward,
/// a person with a help offer on it (any status) or, for a Post only, an
/// admitted member.
const viewerSeesFullChainSql =
    '''
(
  public.beacon_can_read_involvement(b.id, \$1)
  AND (
    b.user_id = \$1
    OR EXISTS (
      SELECT 1 FROM public.beacon_forward_edge fe
      WHERE fe.beacon_id = b.id AND fe.cancelled_at IS NULL
        AND (fe.sender_id = \$1 OR fe.recipient_id = \$1)
    )
    OR EXISTS (
      SELECT 1 FROM public.beacon_help_offer ho
      WHERE ho.beacon_id = b.id AND ho.user_id = \$1
    )
    OR (b.kind = 1 AND EXISTS (
      SELECT 1 FROM public.beacon_participant bp
      WHERE bp.beacon_id = b.id AND bp.user_id = \$1
        AND bp.room_access = ${RoomAccessBits.admitted}
    ))
  )
)''';
