import 'package:tentura_server/domain/entity/constellation_anchor_projection.dart';

/// Shared C2 classification for an authorized pinned Request (Beacon).
enum ConstellationPinnedBeaconLayer {
  /// Readable anchor only; not filter-hidden (permanent non-renderable states).
  dormantAnchor,

  /// Authorized and renderable under lifecycle rules, but excluded by filters.
  filterHidden,

  /// Eligible for [ConstellationAnchorProjection.pinnedRequests] and support.
  visiblePinned,
}

ConstellationPinnedBeaconLayer classifyAuthorizedPinnedBeacon({
  required int status,
  required bool showClosed,
  required bool participatedOnly,
  required bool viewerParticipates,
}) {
  if (!isKnownConstellationBeaconStatus(status)) {
    return ConstellationPinnedBeaconLayer.dormantAnchor;
  }
  final lifecycleOk = constellationBeaconStatusPermittedInField(
    status: status,
    showClosed: showClosed,
  );
  if (!lifecycleOk) {
    if (constellationBeaconStatusPermittedInField(
      status: status,
      showClosed: true,
    )) {
      return ConstellationPinnedBeaconLayer.filterHidden;
    }
    return ConstellationPinnedBeaconLayer.dormantAnchor;
  }
  if (participatedOnly && !viewerParticipates) {
    return ConstellationPinnedBeaconLayer.filterHidden;
  }
  return ConstellationPinnedBeaconLayer.visiblePinned;
}

/// Field queries use Request alias `b` and viewer parameter `$1`.
const fieldViewerParticipatesSql = r'''
(
  b.user_id = $1
  OR EXISTS (
    SELECT 1 FROM public.beacon_commitment_event e
    WHERE e.beacon_id = b.id
      AND e.user_id = $1
      AND e.kind = 1
  )
  OR EXISTS (
    SELECT 1 FROM public.beacon_help_offer_admission_event ae
    WHERE ae.beacon_id = b.id
      AND ae.offer_user_id = $1
      AND ae.action IN (0, 1)
  )
  OR EXISTS (
    SELECT 1 FROM public.beacon_participant bp
    WHERE bp.beacon_id = b.id
      AND bp.user_id = $1
      AND (bp.role = 1 OR bp.room_access = 3)
  )
  OR EXISTS (
    SELECT 1 FROM public.beacon_help_offer ho
    WHERE ho.beacon_id = b.id
      AND ho.user_id = $1
      AND ho.status = 0
      AND NOT EXISTS (
        SELECT 1 FROM public.beacon_help_offer_admission_event ae2
        WHERE ae2.beacon_id = ho.beacon_id
          AND ae2.offer_user_id = ho.user_id
          AND ae2.action IN (2, 3)
          AND ae2.seq = (
            SELECT MAX(ae3.seq)
            FROM public.beacon_help_offer_admission_event ae3
            WHERE ae3.beacon_id = ho.beacon_id
              AND ae3.offer_user_id = ho.user_id
          )
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.beacon_help_offer_coordination c
        WHERE c.offer_beacon_id = ho.beacon_id
          AND c.offer_user_id = ho.user_id
          AND c.response_type = 4
      )
  )
)
''';

/// Bind the Field predicate to a different alias or parameter if needed.
String constellationViewerParticipatesSql({
  required String viewerParam,
  required String beaconAlias,
}) => fieldViewerParticipatesSql
    .replaceAll('b.', '$beaconAlias.')
    .replaceAll(r'$1', viewerParam);

/// Publication + content-read + both block directions. Shared by stored-anchor
/// authorization and upsert; upsert adds [constellationBeaconUpsertStatusSql].
String constellationBeaconContentReadableSql({
  required String viewerParam,
  required String beaconAlias,
}) {
  return '''
$beaconAlias.published_at IS NOT NULL
  AND public.beacon_can_read_content($beaconAlias.id, $viewerParam)
  AND NOT public.block_hides($viewerParam, $beaconAlias.user_id)
  AND NOT public.block_hides($beaconAlias.user_id, $viewerParam)
''';
}

String constellationBeaconUpsertStatusSql({required String beaconAlias}) {
  final statuses = kConstellationUpsertEligibleBeaconStatuses.toList()..sort();
  return "$beaconAlias.status = ANY('{${statuses.join(',')}}'::int[])";
}
