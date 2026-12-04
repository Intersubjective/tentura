import 'package:injectable/injectable.dart';

import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/beacon_display_status_dto.dart';

import '../gql/_g/beacon_display_statuses.data.gql.dart';
import '../gql/_g/beacon_display_statuses.req.gql.dart';

@lazySingleton
class BeaconDisplayRepository {
  BeaconDisplayRepository(this._remoteApiService);

  final RemoteRequestClient _remoteApiService;

  Future<List<BeaconDisplayStatusDto>> fetchDisplayStatuses(
    List<String> beaconIds,
  ) => _fetchDisplayStatuses(beaconIds, checkPendingForwards: false);

  /// Carry the presence of a pending send with the Request's display status.
  Future<BeaconDisplayStatusDto?> fetchDisplayStatusWithPendingForwards(
    String beaconId,
  ) async {
    final rows = await _fetchDisplayStatuses([
      beaconId,
    ], checkPendingForwards: true);
    return rows.firstOrNull;
  }

  Future<List<BeaconDisplayStatusDto>> _fetchDisplayStatuses(
    List<String> beaconIds, {
    required bool checkPendingForwards,
  }) async {
    if (beaconIds.isEmpty) return const [];
    final data = await _remoteApiService
        .request(
          GBeaconDisplayStatusesReq(
            (b) => b.vars
              ..beaconIds.replace(beaconIds)
              ..beaconId = beaconIds.first
              ..checkPendingForwards = checkPendingForwards,
          ),
        )
        .firstLinkResponse(label: 'BeaconDisplayStatuses')
        .then((r) => r.dataOrThrow(label: 'BeaconDisplayStatuses'));
    final hasPendingPlaceholderForwards =
        checkPendingForwards &&
        (data.beaconPendingForwards?.any((row) => row.state == 'pending') ??
            false);
    return [
      for (final row
          in data.beaconDisplayStatuses ??
              const <GBeaconDisplayStatusesData_beaconDisplayStatuses>[])
        beaconDisplayStatusFromGql({
          'beaconId': row.beaconId,
          'status': row.status,
          'phase': row.phase,
          'suggestedAction': row.suggestedAction,
          'slot2Kind': row.slot2Kind,
          'tier': row.tier,
          'reviewClosesAt': row.reviewClosesAt,
          'lastActivityAt': row.lastActivityAt,
          'lifecycleEndedAt': row.lifecycleEndedAt,
          'canCancel': row.canCancel,
          'canDelete': row.canDelete,
          'everAcknowledgedCommitterCount': row.everAcknowledgedCommitterCount,
        }, hasPendingPlaceholderForwards: hasPendingPlaceholderForwards),
    ];
  }
}
