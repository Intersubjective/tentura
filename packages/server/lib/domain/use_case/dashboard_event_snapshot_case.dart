import 'package:injectable/injectable.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/constellation_field_events_port.dart';
import 'package:tentura_server/domain/port/dashboard_read_storage_port.dart';

import '_use_case_base.dart';

@Singleton(order: 2)
final class DashboardEventSnapshotCase extends UseCaseBase {
  DashboardEventSnapshotCase(
    this._events, {
    required super.env,
    required super.logger,
  });

  final ConstellationFieldEventsPort _events;

  final policy = dashboardSnapshotPolicy;

  Future<DashboardEventSnapshot> readSnapshot({
    List<String> displayedRequestIds = const [],
    String? continuation,
  }) async {
    if (displayedRequestIds.length > kConstellationRequestCap) {
      throw ConstellationException(
        constellationCode: ConstellationExceptionCode.invalidTarget,
        description: 'Too many displayed Request ids',
      );
    }
    return _events.readDashboardSnapshot(
      displayedRequestIds: displayedRequestIds,
      continuation: continuation,
    );
  }

  /// For mark-all only. Never expose the frozen identities as a live feed.
  Future<List<DashboardEventIdentity>> resolveSelection(String reference) =>
      _events.resolveSelection(reference);

  Future<void> cleanupExpiredSnapshots() => _events.cleanupExpiredSnapshots();
}
