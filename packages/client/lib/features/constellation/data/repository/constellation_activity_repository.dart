import 'package:injectable/injectable.dart';

import 'package:tentura/data/service/remote_api_service.dart';

import '../../domain/entity/constellation_activity.dart';
import '../../domain/port/constellation_activity_port.dart';
import '../gql/_g/constellation_activity_fetch.req.gql.dart';

@LazySingleton(
  as: ConstellationActivityPort,
  env: [Environment.dev, Environment.prod],
  order: 1,
)
final class ConstellationActivityRepository
    implements ConstellationActivityPort {
  ConstellationActivityRepository(this._remoteApiService);

  final RemoteApiService _remoteApiService;

  @override
  Future<ConstellationActivityAnswer> fetchActivity({
    required List<String> beaconIds,
    required bool replay,
  }) async {
    final response = await _remoteApiService
        .request(
          GConstellationActivityFetchReq((b) {
            b
              ..fetchPolicy = FetchPolicy.NoCache
              ..vars.beaconIds.addAll(beaconIds)
              ..vars.replay = replay;
          }),
        )
        .firstWhere((response) => response.dataSource == DataSource.Link);
    final activity = response
        .dataOrThrow(label: 'ConstellationActivityFetch')
        .constellationActivity;
    final events = <ConstellationActivityEvent>[];
    for (final event in activity.events) {
      final slot = DateTime.tryParse(event.slot)?.toUtc();
      if (slot == null ||
          event.personId.trim().isEmpty ||
          event.beaconId.trim().isEmpty) {
        continue;
      }
      events.add(
        ConstellationActivityEvent(
          personId: event.personId,
          beaconId: event.beaconId,
          slot: slot,
        ),
      );
    }
    return (asOf: DateTime.parse(activity.asOf).toUtc(), events: events);
  }
}
