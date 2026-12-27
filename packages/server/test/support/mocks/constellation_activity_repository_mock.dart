import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/entity/constellation_activity.dart';
import 'package:tentura_server/domain/port/constellation_activity_port.dart';

@Injectable(
  as: ConstellationActivityPort,
  env: [Environment.test],
  order: 1,
)
class ConstellationActivityRepositoryMock implements ConstellationActivityPort {
  @override
  Future<List<ConstellationActivityEvent>> activityOn({
    required String viewerId,
    required String context,
    required Set<String> beaconIds,
    required ConstellationActivityWindow window,
  }) => Future.value(const []);
}
